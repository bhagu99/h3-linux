# Installing, testing and recovering: OnePlus 7 Pro (guacamole)

> **Phase 1 status: experimental and unverified on hardware.** The supported
> path is a *temporary* RAM boot that changes nothing on the phone. Permanent
> installation is not offered yet.

## 1. What can go wrong, and what cannot

* **Unlocking the bootloader erases all user data** on the phone. Back up first.
* A temporary boot (`fastboot boot`) writes **nothing** to the phone. If H3 Linux hangs or shows a black screen, hold **Power for ~10 s**. The phone reboots into whatever was installed before.
* H3 Linux never writes to modem, persist, EFS, calibration, `xbl`, `abl` or any other firmware partition.
* Phase 1 has **no battery reading**, and the Linux charger driver is not used (charging stays under the bootloader's PMIC setup). Don't leave it running unattended, and keep sessions short.

## 2. Requirements

* OnePlus 7 Pro (codename **guacamole**), e.g. GM1910/GM1911/GM1913/GM1917. The T-Mobile GM1915 also needs a carrier unlock token. The **OnePlus 7 Pro 5G** is a different device. The OnePlus 7 (guacamoleb) and 7T (hotdogb) use different device trees. **Do not use this image on any of those.**
* A computer with Android platform-tools (`adb`, `fastboot`). On Windows, install the Google USB driver if `fastboot devices` shows nothing.
* A USB-C data cable.
* To run the helper scripts: bash, curl and Python 3. On Windows, run them from **Git Bash** with `adb`/`fastboot` on `PATH`; the scripts use `python` when `python3` is only the Microsoft Store stub.

Check the device from Android: *Settings → About phone* shows "OnePlus 7 Pro", or `adb shell getprop ro.product.device` prints `guacamole` (or `OnePlus7Pro`, depending on the firmware).

## 3. Back up

1. Back up photos and files. Unlocking wipes them.
2. Optional, needs root (Magisk): `scripts/restore-device.sh backup` dumps `boot`, `dtbo` and `vbmeta` for both slots into `./backup/`, with checksums. It only reads; nothing is written to the phone.
3. Note the firmware version you are running. OxygenOS full OTA packages and the LineageOS images for guacamole let you reinstall Android later.

## 4. Unlock the bootloader (one time, wipes data)

1. *Settings → About phone*: tap *Build number* 7× to unlock Developer options.
2. *Developer options*: enable **OEM unlocking** and **USB debugging**.
3. `adb reboot bootloader`
4. `fastboot flashing unlock` (older OxygenOS: `fastboot oem unlock`), then confirm on the phone with the volume keys and Power.
5. The phone wipes itself and reboots. Set up Android again.

## 5. Phase 1: temporary boot

1. Get `boot.img` from the `h3-os-phase1` CI artifact or a pre-release, check it against `SHA256SUMS`, and put it at `out/boot.img` together with `boot.img.json`. Or build it yourself (README, "Building").
2. Phone into fastboot mode: power off, then hold **Volume Up + Volume Down + Power**.
3. `scripts/temporary-boot.sh`. It checks the image, shows the device's product, slot and unlock state, then asks you to type `boot`.
4. The screen may stay on the boot splash. Within ~30–60 s a USB network adapter (RNDIS) appears on the computer, and the computer gets `172.16.42.2` by DHCP.
5. Collect the evidence: `scripts/collect-report.sh`. It downloads `idle-report.json`, `dmesg-boot.txt` and the sensor snapshot into `out/device-reports/<time>/` and prints the Phase 1 acceptance result.
6. Optional shell: `telnet 172.16.42.1` (root, no password, reachable only over the USB cable). Try `h3-diag --text`, `h3-profile status`, `h3-bench storage`.
7. To leave: run `reboot` in the shell, or hold Power ~10 s.

**If nothing appears on USB:** the kernel may not have booted, or the gadget may have failed. Hold Power ~10 s to recover. Then open an issue with the build's `kernel-manifest.json` and what the screen showed. (Without a working display or USB there is no log in Phase 1. A pstore/ramoops capture is planned.)

**Windows:** a "Remote NDIS Compatible Device" should bind automatically. The in-box `telnet` client may need to be enabled (*Windows features → Telnet Client*), or use PuTTY.

## 6. Persistent storage (Phase 2, needs your explicit decision)

The models (~25 GB) need a filesystem Linux can read. USB is device-mode only (no external drives), and Android's `userdata` is encrypted. The only partition large enough is **userdata, and repurposing it permanently erases Android's data partition**. H3 Linux will never do this automatically: the Phase 2 tooling will require you to type a confirmation naming the partition. Undo by formatting userdata from Android recovery or reflashing stock.

## 7. Restoring Android

* **After a temporary boot:** nothing to restore, just reboot.
* **If boot/dtbo/vbmeta were changed** (only possible in later phases, never by Phase 1 tooling): `scripts/restore-device.sh restore` re-flashes your backed-up images for the current slot, after you type a confirmation. Without a backup, flash the stock or LineageOS images for your exact build with `fastboot`, or use a full OxygenOS OTA package from recovery.
* Relocking the bootloader (`fastboot flashing lock`) wipes data again. Only relock on fully stock, unmodified firmware.

## 8. Firmware for later phases

`scripts/extract-firmware.sh gpu modem` copies the OEM-signed zap shader and modem firmware from your phone (Android, USB debugging; root may be needed for the modem files) into `./firmware/`. Build with `H3_FIRMWARE_DIR=./firmware` for a **local** image. These files are proprietary: never publish an image built with them.
