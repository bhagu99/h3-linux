# api/: Phase 10, not started

Planned: a REST API (`POST /api/generate`, `POST /api/cancel`, `GET /api/status`,
`/api/hardware`, `/api/models`, `/api/jobs[/{id}]`, `/api/output/{id}`,
`/api/health`, `/api/benchmarks`) with a job queue that runs `h3-generate`
under `h3-guard` and exposes its status file (`/run/h3/job.json`).
stable-diffusion.cpp's own `sd-server` (built by the inference package) is the
first candidate backend. The Phase 1 read-only report endpoint
(`rootfs/overlay/etc/init.d/S40h3-http`) is the groundwork.
