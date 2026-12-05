# kernel/

H3 Linux does not fork or vendor a kernel. For the selected `H3_DEVICE`,
`scripts/build-kernel.sh` fetches the tree postmarketOS ships for that phone
(`device/<device>/device.conf`: `KERNEL_GIT`, `KERNEL_TAG`, `KERNEL_COMMIT`,
verified after the fetch), starts from postmarketOS's known-good config
(sha512-verified), merges `device/<device>/kernel.config`, applies the
phase-gated patches in `device/<device>/patches/series`, and fails if any
requested option did not survive `olddefconfig` (`scripts/check-kconfig.sh`).

| Device | Tree | Tag |
|---|---|---|
| OnePlus 6T (`oneplus-fajita`) | `gitlab.com/sdm845-mainline/linux` | `sdm845-7.1-rc1-r0` (+ 2 postmarketOS patches) |
| OnePlus 7 Pro (`oneplus-guacamole`) | `gitlab.postmarketos.org/soc/qualcomm-sm8150/linux` | `v7.0.0-sm8150` |
