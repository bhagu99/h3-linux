# Device tree

H3 Linux does not fork the device tree. It builds
`arch/arm64/boot/dts/qcom/sm8150-oneplus-guacamole.dts` from the pinned
postmarketOS SM8150 kernel (`v7.0.0-sm8150`, see `versions.lock`), plus
whatever is in `../patches/`.

The board file includes `sm8150-oneplus-common.dtsi`, which is shared with
the OnePlus 7 (`guacamoleb`) and 7T (`hotdogb`).

## What the pinned DTS enables (read from source, 2026-12-04)

| Block | State in DTS | Note |
|---|---|---|
| CPU, cpufreq-hw, TSENS thermal zones | enabled (SoC dtsi) | |
| UFS 3.0 (`ufs_mem_hc`, `ufs_mem_phy`) | `okay` | |
| USB-C (`usb_1`, DWC3) | `okay`, `dr_mode = "peripheral"` | gadget only, no host mode |
| Display | `simple-framebuffer` at `0x9C000000`, 1440×3120 | Uses the bootloader's framebuffer. No DSI panel driver, no brightness control. |
| Touchscreen (Samsung S6SY761 on `i2c17`) | `okay` | |
| Wi-Fi (`wifi`, WCN3990) | `okay` | needs the modem running (`remoteproc_mpss` `okay`), firmware and rmtfs/tqftpserv |
| Modem (`remoteproc_mpss`) | `okay` | firmware `qcom/sm8150/oneplus7/modem.mdt` |
| **GPU (`gpu`)** | **`disabled`** | enabled by `../patches/0002-*` (Phase 3) |
| ADSP (`remoteproc_adsp`) | `disabled` | |
| CDSP / Hexagon (`remoteproc_cdsp`) | `disabled` | No Hexagon compute path. |
| SLPI (sensors) | `disabled` | |
| PMIC `pm8150b` fuel gauge / charger | both `disabled` | Drivers exist (`qcom_fg`, `qcom_smbx`, both `=y`). `../patches/0001-*` enables the fuel gauge only (read-only, Phase 2). The charger stays disabled. |
