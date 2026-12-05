# Hardware feasibility assessment

*Research date: 2026-12-04 (OnePlus 7 Pro), 2026-12-05 (OnePlus 6T, [section 2a](#2a-oneplus-6t-fajita)). Every fact below comes from the cited source at the pinned version. Values marked **(estimate)** are calculated, not measured. Nothing in this document has been measured on either phone yet.*

## 1. Verdict

**A minimal MiniMax-H3 video (256×256, 5 frames, 4 steps, no audio) looks technically possible on a 12 GB OnePlus 7 Pro with CPU inference, at a rough cost of tens of minutes per clip (estimate).** No hard blocker has been found that makes it impossible. Four things are unproven and could still stop it:

| # | Risk | Why it matters | How it gets resolved |
|---|---|---|---|
| R1 | No one has reported mainline Linux booting the 7 Pro from these exact pins | Everything depends on Phase 1 | Phase 1 boot test (`scripts/temporary-boot.sh`) |
| R2 | The GPU is **disabled** in every upstream guacamole device tree | Vulkan acceleration needs a DTS patch plus an OEM-signed zap shader. Neither has been tested on this device. | Phase 3: patch `0002` + `scripts/extract-firmware.sh` |
| R3 | The ~25 GB of model files need a Linux-readable partition | USB is peripheral-only (`dr_mode = "peripheral"`), so no external drive. Android's userdata is encrypted. | Phase 2: the user decides whether to reformat userdata (this **destroys Android data**) |
| R4 | Sustained load with passive cooling | A 30+ minute job will throttle. The kernel and h3-guard pause the job instead of overheating. | Phase 9 thermal benchmarks (`h3-bench thermal`) |

## 2. Device support in the pinned kernel

Kernel: postmarketOS SoC tree `gitlab.postmarketos.org/soc/qualcomm-sm8150/linux`, tag `v7.0.0-sm8150` (commit `8e126dbc`). postmarketOS ships this tree for the device (pmaports `device/testing/device-oneplus-guacamole`, category *testing*).

| Feature | Status in pinned tree | Evidence |
|---|---|---|
| 8 CPUs, cpufreq (`qcom,sm8150-cpufreq-hw`) | Supported | `sm8150.dtsi` |
| UFS 3.0 | Enabled | `ufs_mem_hc`/`ufs_mem_phy` `okay` in `sm8150-oneplus-common.dtsi` |
| USB-C | Peripheral (gadget) only | `usb_1_dwc3 { dr_mode = "peripheral"; }` |
| Display | Bootloader framebuffer only (`simple-framebuffer`, 1440×3120) | `sm8150-oneplus-guacamole.dts` |
| Touchscreen (S6SY761) | Enabled | same file |
| Wi-Fi (WCN3990) | Enabled in DT; needs the modem running, OEM firmware, and the `rmtfs` and `tqftpserv` daemons (not packaged in Buildroot) | `&wifi`, `&remoteproc_mpss` |
| Thermal sensors / LMH | Supported (`QCOM_TSENS`, `QCOM_LMH`, CPU/devfreq cooling) | pmOS config |
| **Adreno 640 GPU** | **`status = "disabled"`** | `sm8150-oneplus-common.dtsi` |
| Battery fuel gauge (PM8150B) | Driver built in (`qcom_fg`), **node disabled** | `pm8150b.dtsi` |
| Charger (PM8150B) | Driver built in (`qcom_smbx`), **node disabled**. H3 Linux keeps it disabled. | `pm8150b.dtsi` |
| Hexagon 690 CDSP | `remoteproc_cdsp` **disabled** | `sm8150-oneplus-common.dtsi` |

**Charging and battery safety.** While H3 Linux runs, the Linux charger driver is not bound. Charging stays under the PMIC configuration the bootloader left behind, the same as with postmarketOS on this device today. H3 Linux deliberately does not enable the charger driver: doing so with unverified battery limits (float voltage, current) could be unsafe. The Phase 2 patch enables only the **read-only** fuel gauge, so h3-guard can pause jobs on low or hot battery. Phase 1 has **no battery reading at all**. Do not leave a Phase 1 boot running unattended on battery.

## 2a. OnePlus 6T (fajita)

Kernel: sdm845-mainline `gitlab.com/sdm845-mainline/linux`, tag `sdm845-7.1-rc1-r0` (commit `85f1df2a`), built with postmarketOS's config and its two patches. postmarketOS ships this tree for the device (pmaports `device/community/device-oneplus-fajita`, category *community*, a step above the 7 Pro's *testing*). The McLaren Edition uses the same device tree, with 10 GB RAM and 256 GB storage.

| Feature | Status in pinned tree | Evidence |
|---|---|---|
| 8 CPUs (Kryo 385: Cortex-A75/A55 derived), cpufreq-hw, 2 frequency domains | Supported | `sdm845.dtsi` |
| UFS (2.1) | Enabled | `ufs_mem_hc`/`ufs_mem_phy` `okay` in `sdm845-oneplus-common.dtsi` |
| USB-C | Peripheral (gadget) only | `usb_1_dwc3 { dr_mode = "peripheral"; }` |
| Display | **Real panel driver** (Samsung `s6e3fc2x01`, `DRM_PANEL_SAMSUNG_S6E3FC2X01=y`) | `sdm845-oneplus-fajita.dts` |
| **Adreno 630 GPU** | **`okay`**; zap shader `qcom/sdm845/OnePlus/enchilada/a630_zap.mbn` (OEM-signed, from the user's phone) | `sdm845-oneplus-common.dtsi` |
| Battery fuel gauge (bq27411) | **`okay`**, driver `BATTERY_BQ27XXX_I2C=m` | `&i2c10` in the same file |
| Charger (PMI8998) | **`okay`**, driver `qcom_smbx` (`CHARGER_QCOM_SMB2=m`) | `&pmi8998_charger` |
| ramoops (pstore) | 4 MiB reserved at `0xac300000`, `PSTORE_RAM=y` | `sdm845-oneplus-common.dtsi` |
| Hexagon CDSP | `okay`, but no H3 compute path | same file |

**Charging and battery safety on the 6T.** Unlike the 7 Pro, the 6T's upstream device tree enables the charger, and postmarketOS uses it daily. H3 Linux keeps that baseline unchanged. The limits are explicit: `qcom_smbx.c` programs the float voltage from the battery node's `voltage-max-design-microvolt` (4.4 V) and the fast-charge current from `constant-charge-current-max-microamp` (1.8 A; the DTS notes the 6T's single charger IC). Dash charging is not supported, so charging under Linux is slow. The fuel gauge gives h3-guard battery level and temperature from Phase 1 on.

**Compared with the 7 Pro (estimates, unmeasured).** The SDM845's big cores are an older generation than the SM8150's (A75 versus A76 class) and the storage is UFS 2.1 versus UFS 3.0, so CPU inference and weight streaming will both be slower. The GPU path is much shorter: Turnip supports the Adreno 630, and no device-tree patch is needed. With 10 GB, the McLaren Edition can hold the 6.7 GB DiT plus activations only if little else is resident. `h3-generate` starts by streaming it (docs/MEMORY.md).

## 3. GPU path

* **Mesa Turnip** is Vulkan 1.3 conformant on Adreno 6xx (Collabora, 2026). The Adreno 640 is a6xx gen2 (`chip_ids 0x06040001` in `a6xx_catalog.c`).
* Kernel firmware needs (from `a6xx_catalog.c`): `a630_sqe.fw` and `a640_gmu.bin` (both in linux-firmware), plus the zap shader `a640_zap.mdt`. The zap shader is **OEM-signed and non-redistributable**, so it must come from the user's own phone.
* Buildroot 2026.02.3 packages Mesa 26.0.1 **without a Turnip option**. H3 Linux adds it with `buildroot/patches/0001-package-mesa3d-add-freedreno-vulkan-driver.patch`.
* ggml's Vulkan backend cross-compiles. It needs host `glslc` (not packaged by Buildroot).
* Not supported, and not assumed: CUDA, NVFP4 (the `brurpo/MiniMax-H3-NVFP4-GGUF` files are for Blackwell GPUs), Qualcomm QNN/Hexagon NPU backends. There is no open Hexagon path, and the CDSP is disabled in the DT.
* Unknown until Phase 3 measurements: Turnip's `maxMemoryAllocationSize` and heap size on this device, ggml-vulkan quantized-matmul correctness and speed on Adreno, and whether the msm driver runs headless (no DPU/DSI driver).

## 4. MiniMax-H3 model facts

Sources: `stable-diffusion.cpp` @ `5fdf590e` (`docs/models/minimax_h3.md`, `src/model/diffusion/minimax_h3.hpp`), `unsloth/MiniMax-H3-GGUF` @ `babc040e`, `leejet/MiniMax-H3-GGUF`.

* stable-diffusion.cpp supports MiniMax-H3 natively: T2V, I2V, FL2V (`--init-img`/`--end-img`), Ref2V (`-r`, needs the `ref2va` checkpoint), joint audio, latent hires. **No PyTorch, ComfyUI or Python is needed on the device.**
* Four separate components: `--diffusion-model`, `--llm` (text encoder), `--vae`, `--audio-vae`. Without `--audio-vae` it still runs the joint model but writes no audio track. So **video without audio is possible, but the audio branch is still computed**.
* Constraints: width and height multiples of 32; frames on the `17k+5` grid (5, 22, 39, …); fps fixed at 24; `--cfg-scale 1.0` (distilled, cfg-free).
* DiT config (from source): hidden 5376, 50 layers, FFN 14336, text dim 5120. Pruned checkpoints use low-rank blocks.
* Few-step options exist: pi-H3 4-step adapter (LoRA on the pruned FL2VA) and HyperFlow H3 Flash (4/6/8-step sigma presets).

Smallest verified files (sizes from the HF API, pinned revision):

| Component | File | Size | Fits in RAM? |
|---|---|---|---|
| DiT (T2V/I2V/FL2V) | `minimax_h3_fl2va_pruned-Q2_K.gguf` | 6.72 GB | 12 GB: yes. 8 GB: marginal. 6 GB: no (stream) |
| DiT (Ref2V) | `minimax_h3_ref2va_pruned-Q2_K.gguf` | 6.68 GB | same |
| Text encoder (Qwen3-VL-32B, 50 layers) | `qwen3vl_32b_minimax_h3-Q2_K_M.gguf` | **13.10 GB** | **No, on any variant**. Must stream from storage. |
| Video VAE | `vae/minimax_h3_video_vae_fp16.safetensors` | 5.21 GB | Yes with tiling (12 GB) |
| Audio VAE (optional) | `vae/minimax_h3_audio_vae_fp32.safetensors` | 0.61 GB | Yes |
| **Total (T2V, no audio)** | | **25.03 GB** | |

Smaller text encoder: sd.cpp also documents a 4B Qwen3-VL path with connector weights (`--embeddings-connectors`, P-H3-Image / ClipProj). It would avoid streaming 13 GB per prompt, but its quality and file details are not yet verified for H3 Linux.

**License:** the weights are under the *MiniMax H3 Community License Agreement*, which defines an Applicable Territory and, as reported by community repositories, excludes some jurisdictions (US, EU, UK, South Korea) without a separate license. H3 Linux never ships weights. `scripts/download-models.sh` requires `--accept-minimax-license`.

## 5. Low-memory execution: what already exists

Read from the sd.cpp source at the pinned commit. Nothing here needs to be reimplemented:

| Need | sd.cpp mechanism (verified flag) |
|---|---|
| Stream weights from disk instead of RAM | `--params-backend te=disk` / `diffusion=disk` ("reloads parameters from the model file instead of keeping them in RAM", `docs/guides/backend.md`) |
| Memory-mapped models | `--mmap` |
| Segment the graph when weights do not fit | automatic graph segmentation (`--disable-segmented-compute` turns it off) |
| Async prefetch of the next segment's weights | on by default (`--disable-prefetch` turns it off). Latest commit: "prefetch file-backed weights during segmented execution" |
| Per-device memory budgets | `--max-vram`, `--offload-to-cpu`, `--auto-fit` |
| Attention memory | `--model-args minimax_h3_attn_chunk_budget=<GiB>` (head grouping; 0.25 lowers peak activations) |
| Tiled VAE | `--vae-tiling`, `--temporal-tiling`, `--extra-tiling-args` |
| Per-component backends | `--backend te=cpu,diffusion=vulkan0,...` |

Sequential component loading (text encoder, then DiT, then VAE) is how sd.cpp already runs the pipeline. H3 Linux adds what the phone needs on top: RAM-based residency choice (`h3-generate`), thermal, memory and storage supervision (`h3-guard`), zram and swap profiles (`h3-swap`), and clock profiles (`h3-profile`).

## 6. Compute estimate (estimate, not measured)

Assumptions, all stated:
* DiT FLOPs ≈ 2 × active parameters × tokens per step. The pruned DiT is taken as roughly 15–20 B parameters (inferred from file size and quant type).
* Tokens ≈ (W/32)·(H/32) per latent frame, consistent with the 32-pixel alignment rule. At 256×256 with the minimum frame count, that is about 64–128 video tokens plus text tokens.
* Effective CPU throughput for quantized ggml matmuls on the 855: 30–80 GFLOP/s. Theoretical FP32 NEON peak is about 0.2 TFLOP/s.

| Stage | Work (estimate) | Time on CPU (estimate) |
|---|---|---|
| Text encoder (≈25 B params, ~200 tokens, streamed 13.1 GB) | ~10 TFLOP + 13.1 GB read | 2–6 min |
| DiT, 4 steps at 256×256×5 | ~3–5 TFLOP per step | 4–12 min |
| Video VAE decode (tiled) | unknown | minutes |
| **Total** | | **~10–30 min**, before thermal throttling |

This would put the Adreno 640 (≈0.9 TFLOP/s FP32, ≈1.8 TFLOP/s FP16 theoretical) at a 2–5× potential gain, if ggml-vulkan runs efficiently on Turnip. That is unknown. Every number in this table must be replaced by Phase 6–8 measurements (`h3-bench`, sd.cpp `-v` timings).

## 7. Unsupported or deferred, by design

* Hexagon 690 / QNN acceleration: no open toolchain path, and the CDSP is disabled in the DT.
* Internal display driver (DSI panel): framebuffer only. The UI is a web page served over USB (Phase 10).
* Charger control: left to the PMIC and bootloader. See §2.
* Full ComfyUI compatibility: only a translation of supported parameters is planned (Phase 10). Not claimed.
* Upscaling, 480p and above, 3–5 second clips: tested only after the first clip works (Phase 9).

## Sources

* postmarketOS pmaports @ `dd4a1bc3`: `device/testing/device-oneplus-guacamole/deviceinfo`, `device/testing/linux-postmarketos-qcom-sm8150/{APKBUILD,config-postmarketos-qcom-sm8150.aarch64}`
* Kernel `v7.0.0-sm8150`: `arch/arm64/boot/dts/qcom/{sm8150.dtsi,sm8150-oneplus-common.dtsi,sm8150-oneplus-guacamole.dts,pm8150b.dtsi}`, `drivers/gpu/drm/msm/adreno/a6xx_catalog.c`, `drivers/power/supply/{qcom_fg.c,qcom_smbx.c}`
* LineageOS `android_device_oneplus_sm8150-common` and `android_device_oneplus_guacamole` (lineage-21 `BoardConfig*.mk`)
* Buildroot `2026.02.3`: `package/mesa3d`, `package/linux-firmware`, `package/busybox`
* stable-diffusion.cpp @ `5fdf590e`: `docs/models/minimax_h3.md`, `docs/guides/backend.md`, `examples/common`, `src/model/diffusion/minimax_h3.hpp`, `src/model/vae/minimax_h3_vae.hpp`
* Hugging Face API: `unsloth/MiniMax-H3-GGUF` @ `babc040e`; `leejet/MiniMax-H3-GGUF`
* Collabora, *Mesa on Android: Turnip in CI* (Turnip Vulkan 1.3 conformance on A6xx)
* `ksl16012001/minimax-h3-local` (community desktop measurements; used only as context, not as device data)
