# drivers/

No out-of-tree drivers. Everything H3 Linux needs is in the pinned kernel:
`msm` DRM (Adreno 640), `qcom_fg` (PM8150B fuel gauge), UFS, DWC3, ath10k.

Missing for later phases (userspace, not drivers):
* `rmtfs` and `tqftpserv` (linux-msm) for the modem, which Wi-Fi needs. Not
  packaged by Buildroot; to be added as `buildroot/package/*` in Phase 2.
