# H3 Linux

A minimal, offline Linux OS for the **OnePlus 7 Pro (guacamole, Snapdragon 855)**. Its single purpose is to run MiniMax-H3 video generation locally on the phone.

> **Status: Phase 1 (boot) is built but unverified on hardware.** Nothing here
> has run on a real device yet. See [docs/PHASES.md](docs/PHASES.md) for
> what each phase must prove, and [docs/FEASIBILITY.md](docs/FEASIBILITY.md)
> for what is and isn't possible on this hardware.

## Feasibility in short

* A first video (256×256, 5 frames, 4 steps, no audio) **looks possible on CPU on a 12 GB phone**, at roughly 10–30 minutes per clip (estimate, unmeasured).
* The smallest MiniMax-H3 set totals **25 GB**: DiT 6.7 GB, text encoder 13.1 GB, video VAE 5.2 GB. The text encoder never fits in RAM, so it streams from storage. stable-diffusion.cpp already supports this (`--params-backend te=disk`).
* The **Adreno 640 is disabled** in every upstream device tree. Enabling it needs an H3 DTS patch plus the OEM-signed zap shader from your own phone (Phase 3).
* There is **no Hexagon/NPU path**. **Charging is not controlled by Linux.** Model storage needs userdata, so **wiping Android** is a Phase 2 decision that is yours to make.

## Foundation (all pinned in [versions.lock](versions.lock))

| Layer | Source |
|---|---|
| Kernel | postmarketOS SM8150 tree `v7.0.0-sm8150` + postmarketOS's known-good config + [a small fragment](device/oneplus-guacamole/kernel.config) |
| Boot image | AOSP `mkbootimg`, header v0, appended DTB, postmarketOS offsets ([bootimg.conf](device/oneplus-guacamole/bootimg.conf)) |
| Userspace | Buildroot `2026.02.3`, BusyBox init, glibc (Bootlin toolchain) |
| GPU (Phase 3) | Mesa 26.0.1 Turnip, enabled by [a Buildroot patch](buildroot/patches) |
| Inference | stable-diffusion.cpp `5fdf590e` (native MiniMax-H3, GGUF, CPU/Vulkan) |

## Layout

```
device/oneplus-guacamole/  boot parameters, kernel fragment, phase-gated DTS patches, firmware manifest
buildroot/                 BR2_EXTERNAL tree: defconfig, fragments, packages (h3-guard, stable-diffusion-cpp), Mesa patch
rootfs/overlay/            init scripts (zram, USB net, profiles, report endpoint), /etc/h3 config and profiles
inference/engine/guard/    h3-guard: thermal/memory/storage/battery job supervisor (C)
inference/minimax-h3/      h3-generate: guarded sd-cli wrapper with RAM-aware weight residency
diagnostics/ benchmarks/   h3-diag (JSON hardware report), h3-bench (UFS, thermal, idle RAM)
model-manager/             pinned model manifest (sizes + sha256)
scripts/                   build-kernel, build-rootfs, build-inference, build-boot-image,
                           temporary-boot, restore-device, extract-firmware, download-models, collect-report
tests/                     host test suite, boot image verifier, Phase 1 acceptance evaluator
docs/                      FEASIBILITY, PHASES, INSTALL (+ recovery), MEMORY
```

`api/`, `web-ui/` and `workflow-adapter/` are Phase 10 and contain only a status note. `kernel/` and `drivers/` explain why there is no forked kernel and no out-of-tree driver.

## Building

On GitHub, the `build-os` workflow produces `boot.img`, `initramfs.img`, `rootfs.img`, the kernel, the DTB, manifests and `SHA256SUMS`. `build-inference` produces `h3-inference.tar.gz`. `release` publishes a pre-release. No GPU is needed.

Locally (Ubuntu 24.04 or similar, x86_64 or arm64):

```sh
sudo apt install clang-18 lld-18 llvm-18 flex bison bc libssl-dev libelf-dev dwarves \
                 build-essential rsync cpio unzip file wget python3 git shellcheck
bash scripts/build-kernel.sh        # out/kernel/
bash scripts/build-rootfs.sh        # out/rootfs/
bash scripts/build-boot-image.sh    # out/boot.img (+ verified header in boot.img.json)
bash tests/run-all.sh               # host tests
```

`H3_PHASE=2|3` applies the later-phase DTS patches. `H3_BR_FRAGMENTS="gpu-vulkan inference"` adds the GPU stack and the engine.

## Trying it

Read [docs/INSTALL.md](docs/INSTALL.md) first (unlocking wipes the phone). Then run `scripts/temporary-boot.sh` (RAM-only, writes nothing) followed by `scripts/collect-report.sh`.

## Licenses

H3 Linux code: MIT ([LICENSE](LICENSE)). Third-party components keep their own licenses. Device firmware and MiniMax-H3 weights are never redistributed. The weights' license restricts the territories where they may be used, and `scripts/download-models.sh` requires explicit acceptance.
