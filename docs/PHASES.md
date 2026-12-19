# Development phases and acceptance criteria

A phase is **accepted** only when its criteria are met by measurements from a
real phone of the device it is claimed for (OnePlus 6T and OnePlus 7 Pro are
accepted separately), with the evidence (report files) attached to the PR or
release. A phase is never marked done from an assumed result.

Status key: **built** = the code exists and CI builds it · **unverified** = not yet run on hardware · **accepted** = criteria met with evidence.

| Phase | Status |
|---|---|
| 1 Linux boot | OnePlus 6T: **accepted** (2026-12-19, CI images; latest report `20261219-094922`, CI run 50430263391). OnePlus 7 Pro: built, **unverified**, currently not built by CI |
| 2 Hardware init | 6T: touch (P2.4), Wi-Fi scan (P2.3), storage with automatic mount (P2.2) and swap on storage (P2.5) **met**; battery readings match Android at one point, recharging seen (81% to 100% on a PC USB port, 2026-12-19). 7 Pro: battery monitoring patch written (unverified). |
| 3 GPU | 6T: GPU starts (P3.1) and Vulkan lists Turnip (P3.2): **met**. Vulkan compute correctness (P3.3): **not met on the stock driver** (ggml refuses the Adreno 630); **nearly met on the experimental branch `exp-a630-16bit`** (Mesa 26.3.2 with an H3 driver patch, kernel with a longer GPU watchdog): 14,245 cases pass, 0 fail, no GPU reset with a 600 s watchdog; the run was stopped by hand before its end. P3.4: GPU and CPU matmul throughput measured on that branch. Nothing of the experiment is in `main`. 7 Pro: DTS patch (unverified), GPU untested. |
| 4 Small LLM on CPU | 6T: **met on CPU** with one stated limit (2026-12-19). Greedy output is byte-identical to the x86-64 desktop reference; seeded sampling is repeatable on the phone but differs from the desktop. Speed measured. Vulkan part not applicable (P3.3 not met). |
| 5 Image generation | 6T: **met on CPU** (2026-12-19). A 512×512, 20-step image took 2 h under the thermal guard and matches the desktop image (structure 0.9999, PSNR 43.9 dB). On the experimental GPU branch the same image took 45 min (sampling on the GPU, decode on the CPU) and matches less closely (structure 0.987, PSNR 27.5 dB). |
| 6 H3 validation | not started |
| 7 Memory optimization | wrappers written (`h3-generate`, `h3-swap`, `h3-guard`); not measured |
| 8 First video | not started |
| 9 Performance | not started |
| 10 Product (web UI, REST API, ComfyUI adapter) | not started |

---

## Phase 1: Linux boot

Deliverables per device: `boot.img` (the device's pinned kernel + `-h3` fragment, appended DTB, Buildroot initramfs), USB networking, telnet debug shell, `h3-diag`, `h3-bench`, `h3-guard` sensor monitor, zram.

Procedure: `scripts/temporary-boot.sh`, wait 60 s, then `scripts/collect-report.sh`.

| Gate | Criterion (checked by `tests/phase1-acceptance.py`) |
|---|---|
| P1.1 | `/proc/device-tree/model` is a supported device (`DEVICE_DT_MODEL` in `device/*/device.conf`: "OnePlus 6T", "OnePlus 7 Pro") and the kernel release contains `-h3` |
| P1.2 | CPUs `0-7` online, at least the device's cpufreq policies (`DEVICE_CPUFREQ_POLICIES`: 6T 2, 7 Pro 3) |
| P1.3 | a UFS block device > 50 GB is enumerated |
| P1.4 | the USB gadget is in state `configured` (the host accepted it) |
| P1.5 | ≥1 thermal zone reads 10–100 °C |
| P1.6 | `/dev/zram0` is active swap |
| P1.7 | OnePlus 6T only (`DEVICE_BATTERY_IN_PHASE1="true"`): a `Battery` power supply reports its capacity |
| T1 (target, not a gate) | idle `MemTotal − MemAvailable` < 350 MiB, **measured** 60 s after boot |

Also record: `h3-bench storage` (UFS sequential and random read) and `h3-bench thermal 300`.

### Measured on a OnePlus 6T (2026-12-18, hand-patched image, not yet the CI image)

Phase 1 gates P1.1–P1.7 passed and T1 was met (332 MiB) on an image built by CI at 2848f8a with two init scripts replaced by hand. The status stays **unverified** until an unmodified CI image passes.

* Storage, `/dev/sda`, read-only: 170 MB/s sequential (1 MiB, QD1), 21,389 IOPS random 4 KiB (4 jobs).
* Thermal, 300 s of 8-core load with no supervisor: hottest sensor 37 °C → peak 98.8 °C, 94–95 °C sustained (median 94.6 °C). The CPU zones rise about 40 °C in the first 2 s.
* Why it levels near 95 °C: this kernel's device tree gives the CPU thermal zones no cooling devices. Throttling is left to the chip's hardware limiter (LMh), which the device tree sets to act at 95 °C and release at 94.5 °C. That matches the measurement, and the limiter's interrupt fired, but the lowered clock was not observed directly (`scaling_cur_freq` stayed at maximum). Critical shutdown is at 110 °C.
* `h3-guard` wrapping the same load for 60 s (balanced profile: pause 85 °C, resume 75 °C): the load was paused and resumed about every 2 s, sampled peak 86.7 °C, and it finished normally. So work run under `h3-guard` stays near 85 °C; work run without it goes to 95 °C+.
* Because of that, `h3-bench thermal` now stops the load at the profile's `GUARD_TEMP_KILL_MC` (checked on the phone with a 70 °C limit).
* `h3-guard` checks free storage on `/` unless told otherwise, and the RAM root has 0 MB free, so a command wrapped by hand needs `-s storage_path=DIR` or `-s storage_min_free_mb=0` (the test above used the latter). `h3-generate` already passes its output folder. The boot-time sensor monitor now has this limit switched off.

Second boot (2026-12-19), CI image from 2848f8a repacked with the five scripts changed since (`S01h3-early`, `S05h3-zram`, `S10h3-usb`, `h3-diag`, `h3-bench`), reports collected with the unmodified `collect-report.ps1`: Phase 1 **ACCEPTED** by `tests/phase1-acceptance.py`, T1 339 MiB. USB link about 20 s after `fastboot boot`. With the cursor hidden there were 0 "vblank wait timed out" warnings after 87 s and the load average was 0.31 (first boot: one warning every 1.3 s, load 1.0). Still not a CI-built image.

Third boot (2026-12-19), **unmodified CI image** (run 50371787109, commit c8fc4c1; kernel artifact reused from run 47553676341 because the postmarketOS config server was down, kernel inputs unchanged): Phase 1 **ACCEPTED**, all gates pass, T1 332 MiB, report `20261219-011834`.

P2.3 Wi-Fi on that boot: **met.** `h3-wifi start` mounted `modem_a` read-only, the modem processor reached `running` in about 2 s, `ath10k_snoc` loaded the WCN3990 firmware (WLAN.HL.2.0.c8-00050) and `wlan0` appeared 7 s after the command. `h3-wifi scan` listed 5 networks (-37 to -88 dBm). Notes: the driver reports "invalid MAC address; choosing random", so the address changes every boot; `rmtfs` rejected the modem's requests for OnePlus-specific backup areas (`oem_stanvbk`, `oem_dycnvbk`, `modem_fsg_oem_*`), which H3 Linux deliberately does not hand over. Joining a network is untested.

P2.2 storage and P2.5 swap (2026-12-19, same CI image, after the owner's explicit approval): `h3-storage format ext4` erased `userdata` (`/dev/sda17`, 229 GiB) and made the `h3data` filesystem; mounted at `/data` with 224.5 GiB free. A 64 MiB random file and its SHA-256 survived unmount, a restart through the bootloader and a fresh boot: checksum OK. `h3-swap set 8 /data` created an 8 GiB swap file at priority 10 next to zram (priority 100), leaving 216 GiB free. Found on the way: BusyBox `blkid` in the image reports the label but no filesystem type, so `h3-storage mount` failed until it learned to try ext4 and f2fs when the label is ours (the fixed script was copied to the phone by hand; the boot-time mount by `S15h3-data` needs the next image to be confirmed). Android on this phone no longer starts until `userdata` is formatted from recovery or stock is reflashed.

First Phase 2 readings from the same boot (the 6T needs no `H3_PHASE=2` kernel):

* P2.1 battery, one comparison at full charge: Android two minutes before the boot read 100 %, 4339 mV, 29.7 °C; H3 Linux (`bq27411-0`) read 100 %, 4339 mV, 29.6 °C. A comparison while discharging is still to do.
* Battery under load (240 s of 8-core load under `h3-guard`, then 180 s idle, PC USB port; `battery-load-test.csv`): the battery supplied up to 0.88 A during load, so the load draws more than the 500 mA USB input. The gauge went from 100 % to 90 % (3817 → 3420 mAh, most of it in the first 30 s). **Open: no recharge was seen.** For 4 minutes of idle afterwards the battery current stayed at 0 with the gauge at 90 % and both the battery and the charger still reporting `Full`; the charger's own current and voltage readings were 0 throughout. So the phone ran from USB power at idle, but charging back up under H3 Linux is not demonstrated. Sampled peak temperature under the guard in this run: 91.3 °C.
* `h3-storage status` on the phone (read-only): found `userdata`, no recognisable filesystem (Android's is encrypted), "not formatted by h3-storage". `blkid`, `mkfs.ext4` and `mkfs.f2fs` are in the image.
* P2.4 touch: **met.** `evtest` on the `Synaptics S3706B` recorded 7,377 events in 25 s of tapping and swiping: 24 touch-downs, X from 22 to 1055 (range 0–1079), Y from 28 to 2339 (range 0–2339).
* P2.3 Wi-Fi: all four remote processors are `offline` and their firmware files are missing in this image. Checked on the phone, read-only: the kernel already has what Wi-Fi needs (`ath10k_snoc`, `qcom_q6v5_mss`, in-kernel `qcom_pd_mapper`, `/dev/qcom_rmtfs_mem1`); the `modem_b` partition (vfat) holds `mba.mbn`, `modem.mdt` + 28 segments, `wlanmdsp.mbn`; linux-firmware's `board-2.bin` has the `oneplus_sdm845` variant the device tree asks for. `h3-wifi` mounts that partition read-only instead of copying the files, and runs `rmtfs -r` so the modem's calibration partitions are never written.

## Phase 2: Hardware initialization

| Gate | Criterion |
|---|---|
| P2.1 | `H3_PHASE=2` kernel: `power_supply` shows a Battery with capacity and temperature that track reality (compare with Android's reading taken just before) |
| P2.2 | Persistent storage: an ext4/f2fs filesystem the user explicitly approved (see INSTALL.md §6) mounts at `/data` and survives a reboot |
| P2.3 | Wi-Fi: modem firmware loads (`remoteproc` state `running`) and `wlan0` scans (`h3-wifi start`, `h3-wifi scan`). The `qrtr`, `rmtfs` and `tqftpserv` packages and `h3-wifi` are written and tested against fakes; **never built or run on hardware yet**. |
| P2.4 | Touch input events visible in `evtest` |
| P2.5 | `h3-swap set 8 /data` works and leaves ≥ max(10%, 8 GiB) free |

## Phase 3: GPU acceleration

| Gate | Criterion |
|---|---|
| P3.1 | `H3_PHASE=3` kernel + extracted zap shader: `/dev/dri/renderD128` exists, `dmesg` shows the a6xx GPU initialized, no zap/GMU errors |
| P3.2 | `vulkaninfo --summary` lists Turnip on the phone's GPU (Adreno 630 on the OnePlus 6T, Adreno 640 on the 7 Pro) |
| P3.3 | A Vulkan compute correctness test (ggml `test-backend-ops` for the Vulkan backend, or equivalent) passes, against the CPU reference |
| P3.4 | Measured: FP32/FP16 matmul throughput, `maxMemoryAllocationSize`, heap sizes, recorded in a benchmark JSON |

### Measured on a OnePlus 6T (2026-12-19)

P3.1, done by hand on the Phase 1/2 CI image (no `H3_PHASE=3` kernel is needed on the 6T): Android's `vendor_a` partition mounted read-only (`ext4`, `noload`) holds `a630_sqe.fw`, `a630_gmu.bin` and the zap shader both split (`a630_zap.mdt` + 3 segments) and as one file (`a630_zap.elf`). With the three files linked into `/lib/firmware` (the zap shader as the `.elf`), opening `/dev/dri/renderD128` loaded the firmware and debugfs reported `gpu-initialized: 1`, `revision: 630 (06030002)`, with no zap or GMU error in the kernel log. `h3-gpu firmware` now does this at boot; that script and the Vulkan userspace are **not yet run on hardware**.

P3.2 (2026-12-19): **met.** Image from CI run 50377243040 (Mesa 26.0.1 with the Turnip patch), with unrelated firmware and the Vulkan registry removed by hand so the ramdisk fits (see below). `h3-gpu firmware` ran at boot and linked the three files from `vendor_a`; `vulkaninfo --summary` reports `Turnip Adreno (TM) 630`, `DRIVER_ID_MESA_TURNIP`, Vulkan 1.3.335. `/data` was mounted by `S15h3-data` 10 s into the boot, which closes P2.2.

Confirmed on the unmodified CI image of run 50383555632 (commit c58215c, ramdisk 35,656,638 bytes, report `20261219-023201`): Phase 1 ACCEPTED, `/data` mounted at boot, `h3-gpu status` shows the three firmware files and `gpu-initialized: 1`, `vulkaninfo` lists Turnip Adreno 630, `h3-wifi start` and `scan` work (4 networks). T1 is now over target: 367 MiB idle against 350 MiB, because the Vulkan driver and its libraries sit in the RAM root. `sd-cli` from the Vulkan inference build (CI run 50377207684), copied to `/data/h3/bin`, lists `Vulkan0 Turnip Adreno (TM) 630`; ggml reports `fp16: 0` for this driver.

First P3.4 numbers, from `vulkaninfo` (not yet from a benchmark): one device-local heap of 4.00 GiB (budget 3.60 GiB); `maxMemoryAllocationSize` 0xffffffff (4 GiB − 1); `maxBufferSize` 4 GiB; `maxStorageBufferRange` 128 MiB; `shaderFloat16` and `shaderInt8` true, `storageBuffer16BitAccess` false. The 4 GiB heap and the 128 MiB storage-buffer range are the limits that matter for H3: its denoiser file is 6.7 GB (docs/MEMORY.md), so the whole denoiser cannot sit in GPU memory at once.

Bootloader limit found on the way: the 6T's bootloader starts a 35.7 MB ramdisk but not a 46.5 MB or 54.9 MB one (it answers "Booting OKAY" and returns to fastboot). `device/oneplus-fajita/bootimg.conf` records both sizes; the build warns above the largest size known to work and fails at the smallest known not to.

P3.3 (2026-12-19): **not met on the stock driver.** ggml's `test-backend-ops` (built by CI run 50385080281 from the ggml inside the pinned stable-diffusion.cpp) was run on the phone under `h3-guard` with `-b Vulkan0`. It stopped before the first test: `ggml_vulkan: device Vulkan0 does not support 16-bit storage`, then `Unsupported device`. ggml's Vulkan backend refuses every device without the Vulkan feature `storageBuffer16BitAccess` (the same check is in the pinned llama.cpp, `ggml-vulkan.cpp`). Mesa 26.0.1 sets that feature from `storage_16bit` in `src/freedreno/common/freedreno_devices.py`, which is on for the a650 generation and later and off for the Adreno 630 (`a6xx_gen1`) and the Adreno 640 (`a6xx_gen2`). So with this Mesa neither the OnePlus 6T nor the 7 Pro can use ggml's Vulkan backend, for stable-diffusion.cpp or llama.cpp. `sd-cli --list-devices` still lists `Vulkan0`; listing does not run this check.

P3.3, experiment with the feature forced on (2026-12-19): **failed.** Branch `exp-a630-16bit` carries a one-line Mesa patch (`buildroot/experiments/a630-16bit`) that sets `storage_16bit` for the Adreno 630; CI run 50397274476 built the image. On it `vulkaninfo` reports `storageBuffer16BitAccess = true` and `test-backend-ops test -b Vulkan0` starts. Before it stopped it had printed 2,718 cases OK, 1,872 FAIL and 1,276 "not supported". The failures are 997 results outside tolerance, 780 NaN, 92 infinities and 3 buffer-overrun sentinels, across many operations (CONV_2D, SET_ROWS, GET_ROWS, CONT, MUL, POOL_1D, POOL_2D, ADD, the activation functions), for 32-bit float cases as well as 16-bit ones. It ended with `vk::DeviceLostError`; the kernel logged a GPU hang check and recovery naming the test. The patch is not merged and must not be used for real work. Whether the 32-bit failures come from the patch or would also occur without it cannot be told apart here, because ggml will not start without the feature.

P3.3, same experiment on the newest Mesa release (2026-12-19): **failed the same way.** The branch was moved to Mesa 26.3.2 (version and hashes as in Buildroot master) with the same one-line change; CI run 50429780996. `vulkaninfo` reports `Mesa 26.3.2`, Vulkan 1.3.363 and `storageBuffer16BitAccess = true`. `test-backend-ops` printed 2,644 cases OK, 1,457 FAIL and 983 "not supported", then ended with `vk::DeviceLostError` and the same kernel GPU hang check. Mesa's development branch still leaves `storage_16bit` off for the Adreno 630, and the newest ggml still requires it, so neither a driver update nor a library update fixes this today. That image's ramdisk, 35,867,126 bytes, booted, and is now the largest size known to boot on the 6T.

P3.3, manual driver fix (2026-12-19): **not met, close.** Branch `exp-a630-16bit` (not merged) now carries a real driver patch instead of the one-line switch: `buildroot/experiments/a630-16bit/mesa3d/0001-…patch` against Mesa 26.3.2, and a kernel patch `device/oneplus-fajita/patches/0003-…hangcheck-period.patch`. What the driver patch does on the Adreno 630 only: each storage buffer gets three views, 32-bit first (used exactly as on stock Mesa), then a 16-bit and an 8-bit one; 16-bit and 8-bit loads and stores are single-component typed accesses to their own view; the view is chosen in the last compiler stage. Findings on the way, each from a probe of 228 simple cases (`-o ABS,NEG,ADD,MUL`):

| Driver variant | Probe OK / FAIL | Full test |
|---|---|---|
| 16-bit storage only switched on | 20 / 208 | 2,644 OK, 1,457 FAIL, GPU reset |
| + separate 16-bit view | 114 / 114 (all f32 pass) | 3,890 OK, 700 FAIL, GPU reset |
| + typed, scalar 16-bit access | 215 / 13 (all f16 pass) | 4,217 OK, 373 FAIL, GPU reset |
| + view chosen in the last compiler stage | 215 / 13 | not run |
| + separate 8-bit view (CI run 50452723448) | 226 / 0 | 14,209 OK, 0 FAIL, GPU reset |
| same, GPU watchdog 120 s (CI run 50461323517) | not rerun | 14,233 OK, 0 FAIL, GPU reset |
| same, GPU watchdog 600 s (CI run 50477230224) | not rerun | 14,245 OK, 0 FAIL, 0 GPU resets; **stopped by hand, not finished** |

The last 13 failures were the quantized formats: ggml's shaders read single bytes from buffers without asking for 8-bit storage, and those reads went to the 32-bit view. In both full runs of the last two rows 4,793 cases are reported "not supported" by ggml's Vulkan backend; they are skipped, not passed.

The GPU reset: the msm kernel driver resets the GPU when one job makes no progress for its hangcheck period (500 ms upstream, halved on this GPU). Heavy `CONV_2D` cases ran past that and ended every earlier run; the debugfs setting is not writable under kernel lockdown, so the experiment raises the constant. With 20 s the convolutions pass and the run reaches `FLASH_ATTN_EXT`, where it stops at a case with a 1,024-wide batch (`kv=1024,nb=1024`); neighbouring such cases take 15 to 30 s each. With 120 s it stops in the same group, one case later (after 57 attention cases instead of 33 to 57). Whether that case would finish given more time or is a real GPU lockup is **not known**. The operations that come after `FLASH_ATTN_EXT` in the test have therefore never run on this GPU. Logs: `p33-v4-full.log`, `p33-v5-full.log`, `p33-v4-fa.log`, `p33-v4-fa2.log` on the phone's `/data/h3/reports`.

Later the same day, with 600 s (`2c56b1b`): timed reruns of the attention cases showed the `nb=1024` cases are slow single jobs (15 to 178 s each), not lockups, and the full run went past both earlier stopping points: 14,245 cases passed, 0 failed, no GPU reset in the kernel log. It was then stopped by hand, about 2 h 20 min in and still inside `FLASH_ATTN_EXT`, because the heat it produced kept another guarded job (a chat model) paused: one CPU core sat near 79 °C, above the guard's 75 °C resume point. So P3.3 stays **not met**: no failure has been seen with patch v4, but the test has never run to its end. To close it, rerun on an otherwise idle phone. Log: `p33-v6-600s-stopped.log`.

Chat models on the GPU (same branch, `llama-completion`, 48 tokens, all layers offloaded) are slower than on the CPU by 4 to 8 times: Qwen3 0.6B 1.9 against 12 to 16 tokens/s, 1.7B 0.9 against 5.2, 4B 0.4 against 2.0. On this phone the GPU pays off for image sampling only.

Two further limits seen with real work on this branch: Mesa refuses one shader of the image decoder ("workgroup barrier … impossible to have enough concurrent waves"), a stock guard for a hardware limit that was left alone; and stable-diffusion.cpp's own start-up probe reports a wrong result for its direct-convolution path on the GPU and turns that path off.

P3.4 (2026-12-19, same branch, `test-backend-ops perf -o MUL_MAT` under `h3-guard`; logs `p34-v4-perf.log`, `p34-cpu-perf.log`): **measured**, not yet written to a benchmark JSON. The GPU run was stopped after 48 results; the CPU was timed for five matching cases, 4 threads.

| MUL_MAT case (weights × f32) | GPU (Adreno 630) | CPU (4 threads) |
|---|---|---|
| f16, m=2048 n=512 k=64 | 36.5 GFLOPS | 3.9 GFLOPS |
| f16, m=4096 n=1 k=14336 | 4.2 GFLOPS | 3.8 GFLOPS |
| q4_0, same shape | 4.9 GFLOPS | 15.4 GFLOPS |
| q8_0, same shape | 2.5 GFLOPS | 9.6 GFLOPS |
| q4_K, same shape | 8.2 GFLOPS | 6.4 GFLOPS |

So the GPU wins clearly on batched 16-bit float work and loses on single-vector products with the simple quantized formats. The f32 × f32 case of that shape is "not supported" on the GPU (its 235 MB matrix is over the 128 MiB storage-buffer range). The `vulkaninfo` limits above stand.


Consequence for later phases on the 6T: on `main`, inference runs on the CPU. The experimental branch makes the GPU usable for image sampling (Phase 5 below); merging it is undecided, and it would mean carrying an H3-only Mesa patch and a kernel watchdog change.

CPU instruction set, found on the way (2026-12-19): the 6T's Kryo 385 cores do not have the dot-product instructions (`/proc/cpuinfo` lists `fphp asimdhp asimdrdm atomics lrcpc`, no `asimddp`). The image had been built for GCC's `cortex-a75.cortex-a55`, which turns them on; `llama-completion` died with "Illegal instruction" at the first token. The system is now built for the ARMv8.0 baseline (`BR2_cortex_a72_a53`) and ggml for `armv8.2-a+fp16+rcpc` (`BR2_PACKAGE_H3_GGML_ARM_ARCH` in `device/oneplus-fajita/buildroot.config`). Image from CI run 50397280788: Phase 1 accepted again (report `20261219-042917`, idle RAM 372 MiB, over the T1 target), `/data` mounted at boot, Turnip listed.

## Phase 4: Small LLM inference
P4.1: a small quantized model (for example Qwen3-0.6B Q4) produces deterministic output matching a desktop reference with the same seed, on CPU and (if P3 passed) Vulkan. P4.2: tokens/s measured.

### Measured on a OnePlus 6T (2026-12-19)

Setup: llama.cpp release b13467 (Buildroot package `h3-llama-cpp`, tools from CI run 50397158624), model `Qwen3-0.6B-Q4_K_M.gguf` (397 MB, Apache-2.0, checksum pinned in `versions.lock`) on `/data`, 4 threads, CPU only. The check is `benchmarks/h3-llm-check`: two prompts, 48 tokens each, seed 42, once greedy (temperature 0) and once with the default samplers at temperature 0.8; every case runs twice. The desktop reference is the same script on x86-64 in GitHub Actions (`llm-reference.yml`, run 50391562247, Intel Xeon 6975P-C).

P4.1 on CPU: **met for greedy decoding, not for seeded sampling.**

| Case | Repeatable on the phone | Same bytes as the desktop |
|---|---|---|
| greedy, prompt A | yes | **yes** |
| greedy, prompt B | yes | **yes** |
| seeded (0.8), prompt A | yes | no |
| seeded (0.8), prompt B | yes | no |

The seeded outputs are sensible text on both machines and start to differ after the first words. Sampling picks among close probabilities, and ARM and x86 round floating-point sums differently, so a seed fixes the output on one machine and not across the two. The same four checksums came out again on the rebuilt OS image.

P4.1 on Vulkan: not run (P3.3 not met).

P4.2, tokens per second on the phone's CPU, 4 threads:

| Measurement | Prompt processing | Generation |
|---|---|---|
| Short runs inside the check (5 to 7 prompt tokens, 47 generated) | 36.5 | 12.0 to 16.3 |
| `llama-bench` under `h3-guard` (512 prompt tokens, 128 generated, 5 repetitions) | 18.3 ± 0.4 | 11.7 ± 0.6 |

The `llama-bench` figures include the guard's thermal pauses: it paused and resumed the job about 54 times at the 85 °C pause limit, so they are the sustained, guarded speed and not the peak. The same benchmark on the desktop reference: 545 and 45 tokens per second. Threads were not pinned to the fast cores.

## Phase 5: Image generation
P5.1: `sd-cli` generates a 512×512 image with a small SD model on the device. P5.2: the output looks the same as a desktop run with the same seed, by perceptual comparison. Time and peak RSS recorded.

### Measured on a OnePlus 6T (2026-12-19)

Setup: `sd-cli` from the pinned stable-diffusion.cpp (CI run 50397158624, CPU build), model Stable Diffusion 1.5 pruned EMA-only in 4-bit GGUF (1.57 GB, CreativeML Open RAIL-M, checksum pinned in `versions.lock`) on `/data`, 4 threads, under `h3-guard`. The check is `benchmarks/h3-sd-check`: one prompt, seed 42, 20 Euler steps, guidance 7.0, 512×512, `--rng cpu`. The desktop reference is the same script on x86-64 in GitHub Actions (`sd-reference.yml`, run 50430223393, Intel Xeon 6975P-C).

P5.1: **met.** The phone wrote a 512×512 PNG showing the prompt's subject (a red lighthouse on a coast at sunset).

P5.2: **met.** `tests/compare-images.py` on the phone's and the desktop's image: not byte-identical, PSNR 43.92 dB, structure 0.9999 (correlation of 32×32 grey thumbnails; the pass mark is 0.9). By eye the two cannot be told apart.

| | Phone (CPU, guarded) | Desktop reference |
|---|---|---|
| Total time | 7,200 s (2 h 0 min) | 410 s |
| Sampling, 20 steps | 6,488 s (about 324 s a step) | not separated |
| VAE decode | 708 s | not separated |
| Peak resident memory | 1,957,296 kB (1.87 GiB) | 1,963,260 kB (1.87 GiB) |

The phone's time includes the guard's thermal pauses: it paused and resumed the job 1,775 times at the 85 °C pause limit. The time without pauses was not measured. The battery went from 85% at step 3 to 70% at the end, on a PC USB port that could not keep up with the load.

GPU run (2026-12-19, experimental branch `exp-a630-16bit`, CI run 50452723448, Vulkan build of `sd-cli` from run 50397158624, same script with `H3_SD_EXTRA_ARGS="--backend vae=cpu"`): **the image is generated and passes P5.2's mark, less closely than the CPU run.** With everything on the GPU, sampling finished (1,921 s) but the decode stopped on the Mesa shader refusal described under Phase 3, so the decode runs on the CPU.

| | Phone, CPU | Phone, GPU sampling + CPU decode |
|---|---|---|
| Total time | 7,200 s (2 h 0 min) | 2,677 s (44 min 37 s) |
| Sampling, 20 steps | 6,488 s (about 324 s a step) | 1,943 s (about 97 s a step) |
| VAE decode (CPU in both) | 708 s | 729 s |
| Peak resident memory | 1,957,296 kB | 1,889,720 kB |
| Guard thermal pauses | 1,775 | 1,005 |
| GPU resets | not applicable | 0 |
| Against the desktop image | PSNR 43.92 dB, structure 0.9999 | PSNR 27.51 dB, structure 0.9869 |
| Against the phone's CPU image | (itself) | PSNR 27.60 dB, structure 0.9870 |

Sampling is 3.3 times faster and the whole run 2.7 times faster. By eye the GPU image is the same scene (red lighthouse, orange sky, dark headland) with visible differences in detail: the lamp room is drawn differently and the headland's left edge has another shape. The cause of that difference was not investigated; it may be 16-bit arithmetic on the GPU or a remaining driver error. Peak memory is process RSS and does not show GPU allocations separately.

## Phase 6: MiniMax-H3 validation
P6.1: each component loads on its own (TE, DiT, VAE) and its peak RSS is recorded. P6.2: TE embeddings match a desktop run (cosine similarity > 0.99). P6.3: one DiT step at 256×256×5 completes, with its time measured.

## Phase 7: Memory optimization
P7.1: the full pipeline runs within the RAM variant's limits without the OOM killer: zram + `--params-backend` profiles measured on 12 GB (and on 8 GB/6 GB if devices are available). P7.2: peak RSS per stage and storage bytes read, recorded.

## Phase 8: First video
P8.1: `h3-generate -p "<prompt>" -W 256 -H 256 -f 5 -s 4` produces a playable `.webm` entirely on the phone, in airplane mode (no network). P8.2: the video is recognizably related to the prompt (side-by-side with a desktop run, same seed). P8.3: total time, per-stage time, peak RAM, peak temperature and battery drain recorded.

## Phase 9: Performance
Kernel trimming (only after it is shown to be unneeded), GPU offload of DiT/VAE, thermal tuning, then 320², 480p, 1 s/3 s/5 s, audio, Ref2V. Every claim needs a measurement.

## Phase 10: Standalone product
Offline web UI and REST API (`/api/generate`, `/api/status`, …) served by the device over USB or Wi-Fi, a job queue on top of h3-guard, and a ComfyUI workflow adapter that clearly lists unsupported nodes.
