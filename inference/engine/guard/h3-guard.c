// SPDX-License-Identifier: MIT
/*
 * h3-guard: thermal / memory / storage / battery supervisor for H3 Linux.
 *
 *   h3-guard --once                  print one JSON snapshot and exit
 *   h3-guard --monitor               print a JSON snapshot every interval
 *   h3-guard [opts] -- CMD [ARGS]    run CMD in its own process group and
 *                                    pause / resume / terminate it on limits
 *
 * It only reads sensors and signals the supervised process group. It never
 * writes to thermal, cpufreq, charger or battery controls: the kernel's and
 * the hardware's own protections stay in charge. h3-guard is an extra,
 * earlier, softer layer on top of them.
 *
 * Exit status in supervise mode: the child's status, or
 *   70 thermal limit, 71 memory limit, 72 storage limit, 73 memory pressure,
 *   74 battery limit, 128+N cancelled by signal N, 2 usage error.
 *
 * H3_SYSFS_ROOT (environment) prefixes /sys and /proc paths, for tests.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <getopt.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/statvfs.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define EXIT_THERMAL 70
#define EXIT_MEMORY 71
#define EXIT_STORAGE 72
#define EXIT_PSI 73
#define EXIT_BATTERY 74

struct limits {
	long temp_pause_mc;        /* pause at or above (milli-degC) */
	long temp_resume_mc;       /* resume at or below */
	long temp_kill_mc;         /* terminate at or above */
	long mem_min_avail_kb;     /* terminate below; 0 disables */
	double psi_full_avg10_max; /* terminate above (percent); <0 disables */
	long storage_min_free_mb;  /* terminate below; 0 disables */
	char storage_path[PATH_MAX];
	long battery_min_pct;      /* pause below while discharging; <0 disables */
	long battery_temp_pause_dc;/* pause at or above (deci-degC); 0 disables */
	long battery_temp_kill_dc; /* terminate at or above; 0 disables */
	long interval_ms;
	long kill_grace_s;
	long trip_samples;         /* consecutive samples before terminating */
	char zones[512];           /* comma-separated thermal zone type prefixes, "" = all */
};

struct sample {
	long max_temp_mc;
	char max_zone[64];
	int zones_read;
	long mem_total_kb, mem_avail_kb;
	double psi_full_avg10;     /* -1 if unavailable */
	long storage_free_mb;      /* -1 if unavailable */
	long battery_pct;          /* -1 if unavailable */
	long battery_temp_dc;      /* LONG_MIN if unavailable */
	char battery_status[32];
};

static const char *sysroot = "";
static volatile sig_atomic_t cancel_sig;

static void set_defaults(struct limits *l)
{
	memset(l, 0, sizeof(*l));
	/* Conservative defaults ("balanced"). Profiles in /etc/h3/profiles
	 * override them. They are policy, not measured hardware limits. */
	l->temp_pause_mc = 85000;
	l->temp_resume_mc = 75000;
	l->temp_kill_mc = 95000;
	l->mem_min_avail_kb = 256 * 1024;
	l->psi_full_avg10_max = 60.0;
	l->storage_min_free_mb = 1024;
	strcpy(l->storage_path, "/");
	l->battery_min_pct = 15;
	l->battery_temp_pause_dc = 450;
	l->battery_temp_kill_dc = 500;
	l->interval_ms = 1000;
	l->kill_grace_s = 10;
	l->trip_samples = 3;
}

__attribute__((format(printf, 3, 4)))
static void path_join(char *out, size_t n, const char *fmt, ...)
{
	va_list ap;
	size_t len = (size_t)snprintf(out, n, "%s", sysroot);
	if (len >= n) {
		out[0] = 0; /* prefix too long: yields a path that cannot open */
		return;
	}
	va_start(ap, fmt);
	vsnprintf(out + len, n - len, fmt, ap);
	va_end(ap);
}

/* "<dir>/<name>/<leaf>" into out. Returns -1 if it would not fit, so a
 * truncated path is never opened in place of the intended file. */
static int entry_path(char *out, size_t n, const char *dir, const char *name,
		      const char *leaf)
{
	int r = snprintf(out, n, "%s/%s/%s", dir, name, leaf);
	return (r < 0 || (size_t)r >= n) ? -1 : 0;
}

static int read_str(const char *path, char *buf, size_t n)
{
	FILE *f = fopen(path, "r");
	if (!f)
		return -1;
	if (!fgets(buf, (int)n, f)) {
		fclose(f);
		return -1;
	}
	fclose(f);
	buf[strcspn(buf, "\n")] = 0;
	return 0;
}

static int read_long(const char *path, long *v)
{
	char buf[64], *end;
	if (read_str(path, buf, sizeof(buf)))
		return -1;
	errno = 0;
	*v = strtol(buf, &end, 10);
	return (errno || end == buf) ? -1 : 0;
}

static int zone_selected(const struct limits *l, const char *type)
{
	char list[sizeof(l->zones)], *save = NULL, *tok;
	if (!l->zones[0])
		return 1;
	strcpy(list, l->zones);
	for (tok = strtok_r(list, ",", &save); tok; tok = strtok_r(NULL, ",", &save))
		if (!strncmp(type, tok, strlen(tok)))
			return 1;
	return 0;
}

static void sample_thermal(const struct limits *l, struct sample *s)
{
	char dir[PATH_MAX], p[PATH_MAX + 32], type[64];
	struct dirent *e;
	DIR *d;
	long t;

	s->max_temp_mc = LONG_MIN;
	s->max_zone[0] = 0;
	s->zones_read = 0;
	path_join(dir, sizeof(dir), "/sys/class/thermal");
	if (!(d = opendir(dir)))
		return;
	while ((e = readdir(d))) {
		if (strncmp(e->d_name, "thermal_zone", 12))
			continue;
		if (entry_path(p, sizeof(p), dir, e->d_name, "type") ||
		    read_str(p, type, sizeof(type)))
			continue;
		if (!zone_selected(l, type))
			continue;
		if (entry_path(p, sizeof(p), dir, e->d_name, "temp") ||
		    read_long(p, &t))
			continue;
		/* Ignore sensors reporting nonsense (unpowered, error codes). */
		if (t < -40000 || t > 200000)
			continue;
		s->zones_read++;
		if (t > s->max_temp_mc) {
			s->max_temp_mc = t;
			snprintf(s->max_zone, sizeof(s->max_zone), "%s", type);
		}
	}
	closedir(d);
}

static void sample_memory(struct sample *s)
{
	char p[PATH_MAX], line[256];
	FILE *f;
	s->mem_total_kb = s->mem_avail_kb = -1;
	path_join(p, sizeof(p), "/proc/meminfo");
	if ((f = fopen(p, "r"))) {
		while (fgets(line, sizeof(line), f)) {
			sscanf(line, "MemTotal: %ld kB", &s->mem_total_kb);
			sscanf(line, "MemAvailable: %ld kB", &s->mem_avail_kb);
		}
		fclose(f);
	}
	s->psi_full_avg10 = -1;
	path_join(p, sizeof(p), "/proc/pressure/memory");
	if ((f = fopen(p, "r"))) {
		while (fgets(line, sizeof(line), f))
			if (sscanf(line, "full avg10=%lf", &s->psi_full_avg10) == 1)
				break;
		fclose(f);
	}
}

static void sample_storage(const struct limits *l, struct sample *s)
{
	struct statvfs v;
	s->storage_free_mb = -1;
	if (l->storage_path[0] && !statvfs(l->storage_path, &v))
		s->storage_free_mb = (long)((unsigned long long)v.f_bavail * v.f_frsize / (1024 * 1024));
}

static void sample_battery(struct sample *s)
{
	char dir[PATH_MAX], p[PATH_MAX + 64], type[32];
	struct dirent *e;
	DIR *d;
	s->battery_pct = -1;
	s->battery_temp_dc = LONG_MIN;
	s->battery_status[0] = 0;
	path_join(dir, sizeof(dir), "/sys/class/power_supply");
	if (!(d = opendir(dir)))
		return;
	while ((e = readdir(d))) {
		if (e->d_name[0] == '.')
			continue;
		if (entry_path(p, sizeof(p), dir, e->d_name, "type") ||
		    read_str(p, type, sizeof(type)) || strcmp(type, "Battery"))
			continue;
		if (!entry_path(p, sizeof(p), dir, e->d_name, "capacity"))
			read_long(p, &s->battery_pct);
		if (!entry_path(p, sizeof(p), dir, e->d_name, "temp"))
			read_long(p, &s->battery_temp_dc);
		if (!entry_path(p, sizeof(p), dir, e->d_name, "status"))
			read_str(p, s->battery_status, sizeof(s->battery_status));
		break;
	}
	closedir(d);
}

static void take_sample(const struct limits *l, struct sample *s)
{
	sample_thermal(l, s);
	sample_memory(s);
	sample_storage(l, s);
	sample_battery(s);
}

static void json_str(FILE *f, const char *s)
{
	fputc('"', f);
	for (; *s; s++) {
		if (*s == '"' || *s == '\\')
			fprintf(f, "\\%c", *s);
		else if ((unsigned char)*s < 0x20)
			fprintf(f, "\\u%04x", *s);
		else
			fputc(*s, f);
	}
	fputc('"', f);
}

static void print_json(FILE *f, const struct sample *s, const char *state,
		       const char *reason, pid_t pid)
{
	fprintf(f, "{\"ts\":%ld,\"state\":", (long)time(NULL));
	json_str(f, state);
	fprintf(f, ",\"reason\":");
	json_str(f, reason ? reason : "");
	fprintf(f, ",\"pid\":%ld", (long)pid);
	if (s->zones_read)
		fprintf(f, ",\"max_temp_mc\":%ld,\"max_temp_zone\":", s->max_temp_mc);
	else
		fprintf(f, ",\"max_temp_mc\":null,\"max_temp_zone\":");
	json_str(f, s->max_zone);
	fprintf(f, ",\"zones_read\":%d,\"mem_total_kb\":%ld,\"mem_avail_kb\":%ld",
		s->zones_read, s->mem_total_kb, s->mem_avail_kb);
	if (s->psi_full_avg10 >= 0)
		fprintf(f, ",\"psi_mem_full_avg10\":%.2f", s->psi_full_avg10);
	else
		fprintf(f, ",\"psi_mem_full_avg10\":null");
	fprintf(f, ",\"storage_free_mb\":%ld,\"battery_pct\":%ld", s->storage_free_mb,
		s->battery_pct);
	if (s->battery_temp_dc != LONG_MIN)
		fprintf(f, ",\"battery_temp_dc\":%ld", s->battery_temp_dc);
	else
		fprintf(f, ",\"battery_temp_dc\":null");
	fprintf(f, ",\"battery_status\":");
	json_str(f, s->battery_status);
	fprintf(f, "}\n");
	fflush(f);
}

static void write_status(const char *path, const struct sample *s, const char *state,
			 const char *reason, pid_t pid)
{
	char tmp[PATH_MAX + 8];
	FILE *f;
	if (!path)
		return;
	snprintf(tmp, sizeof(tmp), "%s.tmp", path);
	if (!(f = fopen(tmp, "w")))
		return;
	print_json(f, s, state, reason, pid);
	if (fclose(f) == 0)
		rename(tmp, path);
}

/* Returns an exit code (>0) if the job must be terminated, else 0. */
static int kill_reason(const struct limits *l, const struct sample *s, const char **why)
{
	if (s->zones_read && s->max_temp_mc >= l->temp_kill_mc)
		return *why = "thermal limit", EXIT_THERMAL;
	if (l->battery_temp_kill_dc && s->battery_temp_dc != LONG_MIN &&
	    s->battery_temp_dc >= l->battery_temp_kill_dc)
		return *why = "battery temperature limit", EXIT_BATTERY;
	if (l->mem_min_avail_kb && s->mem_avail_kb >= 0 && s->mem_avail_kb < l->mem_min_avail_kb)
		return *why = "available memory below limit", EXIT_MEMORY;
	if (l->psi_full_avg10_max >= 0 && s->psi_full_avg10 > l->psi_full_avg10_max)
		return *why = "memory pressure (PSI full avg10) above limit", EXIT_PSI;
	if (l->storage_min_free_mb && s->storage_free_mb >= 0 &&
	    s->storage_free_mb < l->storage_min_free_mb)
		return *why = "free storage below limit", EXIT_STORAGE;
	return 0;
}

static int battery_low(const struct limits *l, const struct sample *s)
{
	return l->battery_min_pct >= 0 && s->battery_pct >= 0 &&
	       s->battery_pct < l->battery_min_pct && !strcmp(s->battery_status, "Discharging");
}

static int battery_hot(const struct limits *l, const struct sample *s)
{
	return l->battery_temp_pause_dc && s->battery_temp_dc != LONG_MIN &&
	       s->battery_temp_dc >= l->battery_temp_pause_dc;
}

static const char *pause_reason(const struct limits *l, const struct sample *s)
{
	if (s->zones_read && s->max_temp_mc >= l->temp_pause_mc)
		return "thermal pause threshold";
	if (battery_hot(l, s))
		return "battery temperature pause threshold";
	if (battery_low(l, s))
		return "battery low while discharging";
	return NULL;
}

static int may_resume(const struct limits *l, const struct sample *s)
{
	return (!s->zones_read || s->max_temp_mc <= l->temp_resume_mc) &&
	       !battery_hot(l, s) && !battery_low(l, s);
}

static int set_limit(struct limits *l, const char *key, const char *val)
{
#define NUM(k) if (!strcmp(key, #k)) { l->k = strtol(val, NULL, 10); return 0; }
	NUM(temp_pause_mc) NUM(temp_resume_mc) NUM(temp_kill_mc) NUM(mem_min_avail_kb)
	NUM(storage_min_free_mb) NUM(battery_min_pct) NUM(battery_temp_pause_dc)
	NUM(battery_temp_kill_dc) NUM(interval_ms) NUM(kill_grace_s) NUM(trip_samples)
#undef NUM
	if (!strcmp(key, "psi_full_avg10_max")) {
		l->psi_full_avg10_max = strtod(val, NULL);
		return 0;
	}
	if (!strcmp(key, "storage_path")) {
		snprintf(l->storage_path, sizeof(l->storage_path), "%s", val);
		return 0;
	}
	if (!strcmp(key, "zones")) {
		snprintf(l->zones, sizeof(l->zones), "%s", val);
		return 0;
	}
	return -1;
}

static int load_config(struct limits *l, const char *path)
{
	char line[1024], *k, *v, *eq;
	int lineno = 0;
	FILE *f = fopen(path, "r");
	if (!f) {
		fprintf(stderr, "h3-guard: cannot open %s: %s\n", path, strerror(errno));
		return -1;
	}
	while (fgets(line, sizeof(line), f)) {
		lineno++;
		line[strcspn(line, "\r\n")] = 0;
		k = line + strspn(line, " \t");
		if (!*k || *k == '#')
			continue;
		if (!(eq = strchr(k, '='))) {
			fprintf(stderr, "h3-guard: %s:%d: expected key=value\n", path, lineno);
			fclose(f);
			return -1;
		}
		*eq = 0;
		v = eq + 1;
		k[strcspn(k, " \t")] = 0;
		v += strspn(v, " \t\"");
		v[strcspn(v, "\"")] = 0;
		/* Shell-style profile files carry other keys too: only GUARD_* count. */
		if (strncmp(k, "GUARD_", 6))
			continue;
		char key[64];
		size_t i;
		for (i = 0; k[6 + i] && i < sizeof(key) - 1; i++)
			key[i] = (char)(k[6 + i] >= 'A' && k[6 + i] <= 'Z' ? k[6 + i] + 32 : k[6 + i]);
		key[i] = 0;
		if (set_limit(l, key, v)) {
			fprintf(stderr, "h3-guard: %s:%d: unknown key %s\n", path, lineno, k);
			fclose(f);
			return -1;
		}
	}
	fclose(f);
	return 0;
}

static int validate(const struct limits *l)
{
	if (l->temp_resume_mc >= l->temp_pause_mc || l->temp_pause_mc >= l->temp_kill_mc) {
		fprintf(stderr, "h3-guard: need temp_resume_mc < temp_pause_mc < temp_kill_mc\n");
		return -1;
	}
	if (l->interval_ms < 100 || l->trip_samples < 1 || l->kill_grace_s < 1) {
		fprintf(stderr, "h3-guard: interval_ms >= 100, trip_samples >= 1, kill_grace_s >= 1\n");
		return -1;
	}
	return 0;
}

static void on_signal(int sig)
{
	cancel_sig = sig;
}

static void sleep_ms(long ms)
{
	struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
	while (nanosleep(&ts, &ts) && errno == EINTR && !cancel_sig)
		;
}

/* Terminate the process group: SIGTERM (+SIGCONT if paused), then SIGKILL. */
static int terminate(pid_t pid, const struct limits *l, int *status)
{
	long waited = 0;
	kill(-pid, SIGTERM);
	kill(-pid, SIGCONT);
	while (waited < l->kill_grace_s * 1000) {
		if (waitpid(pid, status, WNOHANG) == pid)
			return 0;
		sleep_ms(100);
		waited += 100;
	}
	kill(-pid, SIGKILL);
	return waitpid(pid, status, 0) == pid ? 0 : -1;
}

static int supervise(const struct limits *l, char **argv, const char *status_path)
{
	struct sample s;
	struct sigaction sa = { 0 };
	const char *why = NULL;
	int status = 0, code, paused = 0;
	long trips = 0;
	pid_t pid;

	sa.sa_handler = on_signal;
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGHUP, &sa, NULL);

	pid = fork();
	if (pid < 0) {
		perror("h3-guard: fork");
		return 1;
	}
	if (pid == 0) {
		setpgid(0, 0);
		signal(SIGINT, SIG_DFL);
		signal(SIGTERM, SIG_DFL);
		signal(SIGHUP, SIG_DFL);
		execvp(argv[0], argv);
		fprintf(stderr, "h3-guard: exec %s: %s\n", argv[0], strerror(errno));
		_exit(127);
	}
	setpgid(pid, pid); /* avoid racing the child's own setpgid */

	for (;;) {
		if (waitpid(pid, &status, WNOHANG) == pid)
			break;
		if (cancel_sig) {
			take_sample(l, &s);
			write_status(status_path, &s, "cancelling", "cancelled", pid);
			terminate(pid, l, &status);
			write_status(status_path, &s, "cancelled", "cancelled", pid);
			return 128 + cancel_sig;
		}
		take_sample(l, &s);
		if ((code = kill_reason(l, &s, &why))) {
			if (++trips >= l->trip_samples) {
				fprintf(stderr, "h3-guard: terminating job: %s\n", why);
				write_status(status_path, &s, "terminating", why, pid);
				terminate(pid, l, &status);
				write_status(status_path, &s, "terminated", why, pid);
				print_json(stderr, &s, "terminated", why, pid);
				return code;
			}
		} else {
			trips = 0;
		}
		if (!paused && (why = pause_reason(l, &s))) {
			kill(-pid, SIGSTOP);
			paused = 1;
			fprintf(stderr, "h3-guard: paused job: %s\n", why);
		} else if (paused && may_resume(l, &s)) {
			kill(-pid, SIGCONT);
			paused = 0;
			why = NULL;
			fprintf(stderr, "h3-guard: resumed job\n");
		}
		write_status(status_path, &s, paused ? "paused" : "running",
			     paused ? why : NULL, pid);
		sleep_ms(l->interval_ms);
	}
	take_sample(l, &s);
	write_status(status_path, &s, "exited", NULL, pid);
	if (WIFEXITED(status))
		return WEXITSTATUS(status);
	if (WIFSIGNALED(status))
		return 128 + WTERMSIG(status);
	return 1;
}

static void usage(FILE *f)
{
	fprintf(f,
		"usage: h3-guard [options] --once | --monitor | -- CMD [ARGS...]\n"
		"  -c, --config FILE      load GUARD_* keys from FILE (repeatable)\n"
		"  -s, --set KEY=VALUE    override one limit (e.g. temp_kill_mc=90000)\n"
		"  -S, --status-file F    write the latest JSON status to F (atomically)\n"
		"      --once             print one JSON snapshot\n"
		"      --monitor          print a JSON snapshot every interval\n"
		"      --print-limits     print the effective limits\n");
}

int main(int argc, char **argv)
{
	static const struct option opts[] = {
		{ "config", required_argument, 0, 'c' },
		{ "set", required_argument, 0, 's' },
		{ "status-file", required_argument, 0, 'S' },
		{ "once", no_argument, 0, 'o' },
		{ "monitor", no_argument, 0, 'm' },
		{ "print-limits", no_argument, 0, 'p' },
		{ "help", no_argument, 0, 'h' },
		{ 0, 0, 0, 0 },
	};
	struct limits l;
	struct sample s;
	const char *status_path = NULL;
	int c, once = 0, monitor = 0, print_limits = 0;
	char *eq;

	if (getenv("H3_SYSFS_ROOT"))
		sysroot = getenv("H3_SYSFS_ROOT");
	set_defaults(&l);

	while ((c = getopt_long(argc, argv, "+c:s:S:h", opts, NULL)) != -1) {
		switch (c) {
		case 'c':
			if (load_config(&l, optarg))
				return 2;
			break;
		case 's':
			if (!(eq = strchr(optarg, '='))) {
				usage(stderr);
				return 2;
			}
			*eq = 0;
			if (set_limit(&l, optarg, eq + 1)) {
				fprintf(stderr, "h3-guard: unknown limit %s\n", optarg);
				return 2;
			}
			break;
		case 'S': status_path = optarg; break;
		case 'o': once = 1; break;
		case 'm': monitor = 1; break;
		case 'p': print_limits = 1; break;
		case 'h': usage(stdout); return 0;
		default: usage(stderr); return 2;
		}
	}
	if (validate(&l))
		return 2;

	if (print_limits) {
		printf("temp_pause_mc=%ld\ntemp_resume_mc=%ld\ntemp_kill_mc=%ld\n"
		       "mem_min_avail_kb=%ld\npsi_full_avg10_max=%.2f\n"
		       "storage_min_free_mb=%ld\nstorage_path=%s\nbattery_min_pct=%ld\n"
		       "battery_temp_pause_dc=%ld\nbattery_temp_kill_dc=%ld\n"
		       "interval_ms=%ld\nkill_grace_s=%ld\ntrip_samples=%ld\nzones=%s\n",
		       l.temp_pause_mc, l.temp_resume_mc, l.temp_kill_mc, l.mem_min_avail_kb,
		       l.psi_full_avg10_max, l.storage_min_free_mb, l.storage_path,
		       l.battery_min_pct, l.battery_temp_pause_dc, l.battery_temp_kill_dc,
		       l.interval_ms, l.kill_grace_s, l.trip_samples, l.zones);
		return 0;
	}
	if (once || monitor) {
		do {
			const char *why = NULL;
			take_sample(&l, &s);
			kill_reason(&l, &s, &why);
			if (!why)
				why = pause_reason(&l, &s);
			print_json(stdout, &s, "monitor", why, 0);
			write_status(status_path, &s, "monitor", why, 0);
			if (monitor)
				sleep_ms(l.interval_ms);
		} while (monitor && !cancel_sig);
		return 0;
	}
	if (optind >= argc) {
		usage(stderr);
		return 2;
	}
	return supervise(&l, argv + optind, status_path);
}
