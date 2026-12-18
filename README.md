# H3 Linux

A minimal, offline Linux OS for OnePlus phones. Its single purpose is to run MiniMax-H3 video generation locally on the phone.

| Device | Codename | SoC | RAM | Kernel |
|---|---|---|---|---|
| **OnePlus 6T** (incl. McLaren Edition) | `oneplus-fajita` | Snapdragon 845 | 6/8/10 GB | sdm845-mainline `sdm845-7.1-rc1-r0` |
| **OnePlus 7 Pro** | `oneplus-guacamole` | Snapdragon 855 | 6/8/12 GB | postmarketOS `v7.0.0-sm8150` |

> **Status: Phase 1 (boot) is built but unverified on hardware.** Nothing here
> has run on a real device yet. See [docs/PHASES.md](docs/PHASES.md) for
> what each phase must prove, and [docs/FEASIBILITY.md](docs/FEASIBILITY.md)
> for what is and isn't possible on this hardware.

## Feasibility in short

* A first video (256×256, 5 frames, 4 steps, no audio) **looks possible on CPU on a 10–12 GB phone**, at roughly tens of minutes per clip (estimate, unmeasured). The 6T's older CPU will be slower than the 7 Pro's.
* The smallest MiniMax-H3 set totals **25 GB**: DiT 6.7 GB, text encoder 13.1 GB, video VAE 5.2 GB. The text encoder never fits in RAM, so it streams from storage. stable-diffusion.cpp already supports this (`--params-backend te=disk`).
* **OnePlus 6T:** the mainline device tree already enables the display, the Adreno 630 GPU, the fuel gauge and the charger. The GPU still needs the OEM-signed zap shader from your own phone (Phase 3).
* **OnePlus 7 Pro:** the Adreno 640 is disabled in every upstream device tree; enabling it needs an H3 DTS patch plus the zap shader (Phase 3). Charging is not controlled by Linux.
* There is **no Hexagon/NPU path**. Model storage needs userdata, so **wiping Android** is a Phase 2 decision that is yours to make.

## Foundation

Shared pins are in [versions.lock](versions.lock); each device's kernel pin is in `device/<device>/device.conf`.

| Layer | Source |
|---|---|
| Kernel | The tree postmarketOS ships for each device + postmarketOS's known-good config + a small fragment ([6T](device/oneplus-fajita/kernel.config), [7 Pro](device/oneplus-guacamole/kernel.config)) |
| Boot image | AOSP `mkbootimg`, header v0, appended DTB, postmarketOS offsets ([6T](device/oneplus-fajita/bootimg.conf), [7 Pro](device/oneplus-guacamole/bootimg.conf)) |
| Userspace | Buildroot `2026.02.3`, BusyBox init, glibc (Bootlin toolchain) |
| GPU (Phase 3) | Mesa 26.0.1 Turnip, enabled by [a Buildroot patch](buildroot/patches) |
| Inference | stable-diffusion.cpp `5fdf590e` (native MiniMax-H3, GGUF, CPU/Vulkan) |

## Layout

```
device/<device>/           device.conf (kernel pin, identity), boot parameters, kernel fragment,
                           Buildroot CPU type, phase-gated kernel patches, firmware manifest
buildroot/                 BR2_EXTERNAL tree: shared defconfig, fragments, packages (h3-guard, stable-diffusion-cpp), Mesa patch
rootfs/overlay/            init scripts (zram, USB net, profiles, report endpoint), /etc/h3 config and profiles
inference/engine/guard/    h3-guard: thermal/memory/storage/battery job supervisor (C)
inference/minimax-h3/      h3-generate: guarded sd-cli wrapper with RAM-aware weight residency
diagnostics/ benchmarks/   h3-diag (JSON hardware report), h3-bench (UFS, thermal, idle RAM)
model-manager/             pinned model manifest (sizes + sha256)
scripts/                   build-kernel, build-rootfs, build-inference, build-boot-image,
                           temporary-boot, restore-device, partitions (backup/restore all partitions),
                           backup-phone, extract-firmware, download-models, collect-report; windows/ (.cmd)
tests/                     host test suite, boot image verifier, Phase 1 acceptance evaluator
docs/                      FEASIBILITY, PHASES, INSTALL (+ recovery), MEMORY
```

`api/`, `web-ui/` and `workflow-adapter/` are Phase 10 and contain only a status note. `kernel/` and `drivers/` explain why there is no forked kernel and no out-of-tree driver.

## Building

On GitHub, the `build-os` workflow builds the OnePlus 6T (the OnePlus 7 Pro is switched off in the workflow's device list until someone can test it) and produces an `h3-os-<device>-phase1` artifact: `boot.img`, `initramfs.img`, `rootfs.img`, the kernel, the DTB, manifests and `SHA256SUMS`. `build-inference` produces `h3-inference.tar.gz` per device. `release` publishes a pre-release with every file prefixed by its device. No GPU is needed.

Locally (Ubuntu 24.04 or similar, x86_64 or arm64), choose the device with `H3_DEVICE` (default `oneplus-guacamole`):

```sh
sudo apt install clang-18 lld-18 llvm-18 flex bison bc libssl-dev libelf-dev dwarves \
                 build-essential rsync cpio unzip file wget python3 git shellcheck
export H3_DEVICE=oneplus-fajita     # OnePlus 6T
bash scripts/build-kernel.sh        # out/kernel/
bash scripts/build-rootfs.sh        # out/rootfs/
bash scripts/build-boot-image.sh    # out/boot.img (+ verified header and device in boot.img.json)
bash tests/run-all.sh               # host tests
```

`H3_PHASE=2|3` applies the later-phase kernel patches. `H3_BR_FRAGMENTS="gpu-vulkan inference"` adds the GPU stack and the engine. Build trees are kept per device in `build/<device>/`; `out/` holds the last build, and the scripts refuse to combine a kernel and a rootfs built for different devices.

## Trying it

Read [docs/INSTALL.md](docs/INSTALL.md) first (unlocking wipes the phone). Then run `scripts/temporary-boot.sh` (loads into RAM; on the OnePlus 6T a slot with an erased `dtbo` is needed first, see INSTALL section 5; it reads the target device from `boot.img.json`) followed by `scripts/collect-report.sh`.

## Licenses

H3 Linux code: MIT ([LICENSE](LICENSE)). Third-party components keep their own licenses; the two kernel patches in `device/oneplus-fajita/patches/` are copied from postmarketOS (GPL-2.0, like the kernel). Device firmware and MiniMax-H3 weights are never redistributed. The weights' license restricts the territories where they may be used, and `scripts/download-models.sh` requires explicit acceptance.
