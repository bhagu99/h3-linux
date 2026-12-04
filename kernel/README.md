# kernel/

H3 Linux does not fork or vendor a kernel. `scripts/build-kernel.sh` fetches
the pinned postmarketOS SM8150 tree (`versions.lock`: `KERNEL_GIT`,
`KERNEL_TAG`, `KERNEL_COMMIT`, verified after the fetch), starts from
postmarketOS's known-good config (sha512-verified), merges
`device/oneplus-guacamole/kernel.config`, applies the phase-gated patches in
`device/oneplus-guacamole/patches/series`, and fails if any requested option
did not survive `olddefconfig` (`scripts/check-kconfig.sh`).
