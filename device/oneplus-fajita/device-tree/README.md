# Device tree

H3 Linux does not fork the device tree. It builds
`arch/arm64/boot/dts/qcom/sdm845-oneplus-fajita.dts` from the pinned
sdm845-mainline kernel (`sdm845-7.1-rc1-r0`, see `../device.conf`). There
are no H3 device-tree patches for this device.

The board file includes `sdm845-oneplus-common.dtsi`, which is shared with
the OnePlus 6 (`enchilada`). The McLaren Edition of the 6T uses the same
`fajita` device tree; it differs in RAM (10 GB) and storage (256 GB).

## What the pinned DTS enables (read from source, 2026-12-05)

| Block | State in DTS | Note |
|---|---|---|
| CPU, cpufreq-hw (2 domains), TSENS thermal zones | enabled (SoC dtsi) | |
| UFS (`ufs_mem_hc`, `ufs_mem_phy`) | `okay` | |
| USB-C (`usb_1`, DWC3) | `okay`, `dr_mode = "peripheral"` | gadget only, no host mode |
| Display (`mdss`, `mdss_dsi0`, Samsung `s6e3fc2x01` panel) | `okay` | Real panel driver (`DRM_PANEL_SAMSUNG_S6E3FC2X01=y`), so the kernel console should be visible. postmarketOS adds `console=ttyMSM0,115200` to work around a display init race; H3 Linux does the same. |
| Touchscreen (Synaptics RMI4 on `i2c12`) | `okay` | |
| **GPU (`gpu`, Adreno 630)** | **`okay`** | needs the OEM-signed zap shader `qcom/sdm845/OnePlus/enchilada/a630_zap.mbn` (see `../firmware-manifest.json`, Phase 3) |
| **Fuel gauge (`bq27411` on `i2c10`)** | **`okay`** | `BATTERY_BQ27XXX_I2C=m`, loaded from its modalias by `S01h3-early`. Battery level and temperature should be readable from Phase 1 (gate P1.7). |
| **Charger (`pmi8998_charger`)** | **`okay`** | Upstream `qcom_smbx` driver (`CHARGER_QCOM_SMB2=m`) with the DTS battery limits (1.8 A, 4.4 V). H3 Linux does not change them. Dash charging is not supported upstream. |
| ramoops (`0xac300000`, 4 MiB) | reserved | `PSTORE_RAM=y`: can keep a crashed boot's kernel log across a warm reboot into Linux (`/sys/fs/pstore`). Not used by the H3 tools yet. |
| Modem, ADSP, CDSP, SLPI, IPA, Venus | `okay` | Their firmware is not shipped (H3 Linux is offline and does not need them). Load errors for them in Phase 1 are expected. No Hexagon compute path. |
| Wi-Fi (WCN3990) | `okay` | needs the modem; not used. |
