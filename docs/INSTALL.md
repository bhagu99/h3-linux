# Installing, testing and recovering: OnePlus 6T and OnePlus 7 Pro

> **Phase 1 status: experimental and unverified on hardware.** The supported
> path is a *temporary* RAM boot that changes nothing on the phone. Permanent
> installation is not offered yet.

## 1. What can go wrong, and what cannot

* **Unlocking the bootloader erases all user data** on the phone. Back up first.
* A temporary boot (`fastboot boot`) loads H3 Linux into memory and writes nothing itself. **But the OnePlus 6T's bootloader only starts it from a slot whose `dtbo` partition is erased** (section 5, "Prepare a slot"): that one-time step changes the phone and is undone from fastboot. Confirmed on a OnePlus 6T; expected, but unverified, on the OnePlus 7 Pro. If H3 Linux hangs or shows a black screen, hold **Power for ~10 s** (OnePlus 6T: **Power + Volume Up** for 10–15 s; a forced restart needs working buttons). The phone reboots into whatever was installed before.
* H3 Linux never writes to modem, persist, EFS, calibration, `xbl`, `abl` or any other firmware partition on its own. The partition restore tool (section 7) writes one of them only when you name it, add `--critical` and type `restore critical`.
* Battery and charging differ per device:
  * **OnePlus 6T:** the battery level is read from the fuel gauge (Phase 1 gate P1.7). The upstream Linux charger driver manages charging with the device tree's limits (1.8 A, 4.4 V); dash charging is not supported, so charging is slow.
  * **OnePlus 7 Pro:** Phase 1 has **no battery reading**, and the Linux charger driver is not used (charging stays under the bootloader's PMIC setup).
  * Either way: don't leave it running unattended, and keep sessions short.

## 2. Requirements

* One of these phones, and the image built for it (`H3_DEVICE`, recorded in `boot.img.json`):

  | Phone | `H3_DEVICE` | Notes |
  |---|---|---|
  | **OnePlus 6T** (codename **fajita**), including the **McLaren Edition** | `oneplus-fajita` | If your 6T was sold by T-Mobile, unlocking also needs an unlock token from OnePlus. The OnePlus 6 (enchilada) is a different device. |
  | **OnePlus 7 Pro** (codename **guacamole**), e.g. GM1910/GM1911/GM1913/GM1917 | `oneplus-guacamole` | The T-Mobile GM1915 also needs a carrier unlock token. The OnePlus 7 Pro 5G, the OnePlus 7 (guacamoleb) and the 7T (hotdogb) are different devices. |

  **Never boot an image on a phone it was not built for.** `scripts/temporary-boot.sh` shows the image's target and asks you to confirm.
* A computer with Android platform-tools (`adb`, `fastboot`). On Windows, install the Google USB driver if `fastboot devices` shows nothing.
* A USB-C data cable.
* To run the helper scripts: bash, curl and Python 3. On Windows, run them from **Git Bash** with `adb`/`fastboot` on `PATH`; the scripts use `python` when `python3` is only the Microsoft Store stub.

Check the device from Android: *Settings → About phone* shows the model, and `adb shell getprop ro.product.device` prints the codename (`fajita` / `guacamole`) or a product name such as `OnePlus6T` / `OnePlus7Pro`, depending on the firmware.

## 3. Back up

Unlocking wipes everything on the phone. Back up **before** step 4.

1. **First, inside Android** (things a cable backup cannot reach without root): turn on Google backup for contacts, calendar, SMS and call history (*Settings → Google → Backup*), and use each app's own backup for chats (e.g. WhatsApp → *Chats → Chat backup*). Wait for them to finish.
2. **Then over the cable:** phone unlocked (past the lock screen), USB debugging on, the "Allow USB debugging?" prompt accepted. Turn on *Developer options → Stay awake* (screen stays on while charging) or set a long screen timeout: if the phone locks or sleeps during a long copy, adb can lose it. If that happens, the script stops and waits for the phone; once it is back (cable in, phone unlocked), the script picks up where it stopped.

   **Windows (no bash needed):** double-click `scripts\windows\backup-phone.cmd`. It saves to `backup\phone-<model>-<date>\` in this folder. To choose the folder, run it from a Command Prompt instead:

   ```bat
   scripts\windows\backup-phone.cmd D:\PhoneBackup
   ```

   If `adb` is not installed, it offers to download Google's Platform-Tools (about 15 MB) into `%LOCALAPPDATA%\H3Linux` and only does so after you type `yes`.

   **Linux / macOS / Git Bash:**

   ```sh
   bash scripts/backup-phone.sh                  # into backup/phone-<model>-<date>/
   bash scripts/backup-phone.sh /e/PhoneBackup   # or a folder of your choice
   ```

   It copies the whole internal storage (photos, videos, downloads, documents, music, `Android/media`), the APK files of your installed apps and the app list, then checks every file's size against the phone and writes `SHA256SUMS`. It only reads from the phone. Run it again with the same folder to fetch anything still missing (files already copied are not copied again). If `not-copied.txt` is not empty, those files have names Windows cannot store: rename them on the phone and re-run.
3. A copy of every partition (the whole OS, plus the phone's IMEI and calibration data) needs root, which needs an unlocked bootloader. Unlocking erases only user data, so do it right after the unlock: see "Save all partitions" in step 4.
4. Note the firmware version you are running. OxygenOS full OTA packages and the LineageOS images for your device let you reinstall Android later.

## 4. Unlock the bootloader (one time, wipes data)

1. *Settings → About phone*: tap *Build number* 7× to unlock Developer options.
2. *Developer options*: enable **OEM unlocking** and **USB debugging**.
3. `adb reboot bootloader`
4. `fastboot flashing unlock` (older OxygenOS: `fastboot oem unlock`), then confirm on the phone with the volume keys and Power.
5. The phone wipes itself and reboots. Set up Android again.

### Save all partitions (right after unlocking, before anything else)

Unlocking leaves every partition except user data untouched, so this is the moment to save an image of each one: the Android system of both slots (`boot`, `dtbo`, `vbmeta`, `system`, `vendor`, …) and the partitions unique to your phone (`persist`, `modemst1`/`modemst2`, `fsg`: IMEI, Wi-Fi/Bluetooth addresses and sensor calibration, which no download can replace). Each one is saved as a raw `.img` file, the format `fastboot flash` writes back. (`.iso` is a CD/DVD format and does not apply to phone partitions.)

Reading partitions needs root. Use either:

* **A recovery booted temporarily (installs nothing):** download TWRP for your exact model (OnePlus 6T: *fajita*; OnePlus 7 Pro: *guacamole*) from its official site, `adb reboot bootloader`, then `fastboot boot twrp-….img`. Run the backup once its screen is up. If it asks to decrypt data, cancel: data is not needed.
* **Or Magisk root in Android.** When the backup starts, accept the Magisk prompt that asks whether to grant root to the shell.

Then, with the phone on the cable:

* **Windows:** double-click `scripts\windows\backup-partitions.cmd` (needs [Python 3](https://www.python.org/downloads/)).
* **Linux / macOS / Git Bash:** `python3 scripts/partitions.py backup`

It saves to `backup\partitions-<model>-<serial>-<date>\`: one `.img` per partition, `partitions.json` (size and SHA-256 of each image) and `SHA256SUMS`. It only reads from the phone. Each image is checked against a checksum computed on the phone. If the cable drops, run it again with the same folder (`backup-partitions.cmd <folder>`) to continue.

* Expect about 10–15 GB. `userdata` is skipped: it is the size of your storage, encrypted, and cannot be decrypted after an unlock. `--include-userdata` saves it anyway.
* Partitions the running system is writing to (e.g. `metadata`, `misc`, logs) are reported as *changed while reading*. Run the backup from a recovery to get exact copies of those.
* **Keep this folder private and keep two copies** (e.g. on an external drive). It holds your IMEI, and it can only be used on this phone. `scripts\windows\partitions.cmd verify` (or `python3 scripts/partitions.py verify`) re-checks every image.

## 5. Phase 1: temporary boot

1. Get `boot.img` and `boot.img.json` for your phone: the `h3-os-oneplus-fajita-phase1` (6T) or `h3-os-oneplus-guacamole-phase1` (7 Pro) CI artifact, or the device-prefixed files of a pre-release. Check them against `SHA256SUMS` and keep the two files together. Or build them yourself (README, "Building").
2. **Prepare a slot (OnePlus 6T: required; changes the phone).** The bootloader merges the Android hardware overlays from the `dtbo` partition into any kernel it starts. They do not fit the mainline kernel, so with a stock `dtbo` the phone accepts the image (`Booting OKAY`) and stays in fastboot mode. Use the **spare** slot, so the slot Android runs from stays untouched. In fastboot mode (next step), with a partition backup made first (step 4):

   ```
   fastboot getvar current-slot        # e.g. "b": that is your Android slot
   fastboot erase dtbo_a               # the OTHER slot
   fastboot set_active a
   fastboot reboot bootloader
   ```

   From now on a normal restart ends in fastboot mode instead of Android, until you switch back: `fastboot set_active b`, then `fastboot reboot`.

   **Repeat `fastboot set_active a` and `fastboot reboot bootloader` before every later H3 boot.** H3 Linux never marks the slot as booted successfully, so after a few restarts the bootloader marks it unbootable and returns to the Android slot by itself (seen on the 6T: the phone then starts Android, or `fastboot boot` stays in fastboot again). A second `fastboot boot` in the same fastboot session fails with "Load Error": restart the bootloader first.
3. Phone into fastboot mode, with Android running and USB debugging on: `adb reboot bootloader`. Or with the keys, from power off:
   * **OnePlus 6T:** hold **Volume Up + Power**.
   * **OnePlus 7 Pro:** hold **Volume Up + Volume Down + Power**.
4. `scripts/temporary-boot.sh path/to/boot.img` (default `out/boot.img`). It checks the image against `boot.img.json`, names the phone the image is for, shows the device's product, slot and unlock state, then asks you to type `boot`.
5. On the **OnePlus 6T** the kernel console appears on the screen (confirmed on hardware). On the **OnePlus 7 Pro** the screen may stay on the boot splash. On both, within ~30–60 s a USB network adapter (RNDIS) appears on the computer, and the computer gets `172.16.42.2` by DHCP.
   **Windows (no bash needed):** `scripts\windows\temporary-boot.cmd path\to\boot.img` does the same checks, and `scripts\windows\collect-report.cmd` is the Windows version of the next step. If `fastboot devices` shows nothing while the phone displays the fastboot screen, the Windows fastboot driver is missing: in Device Manager, update the driver of the *Android* device with Google's USB Driver (*Have Disk…* → `android_winusb.inf` → *Android Bootloader Interface*).
6. Collect the evidence: `scripts/collect-report.sh`. It downloads `idle-report.json`, `dmesg-boot.txt` and the sensor snapshot into `out/device-reports/<time>/` and prints the Phase 1 acceptance result.
7. Optional shell: `telnet 172.16.42.1` (root, no password, reachable only over the USB cable). Try `h3-diag --text`, `h3-profile status`, `h3-bench storage`.
8. To leave: run `reboot` in the shell, or hold Power ~10 s (OnePlus 6T: Power + Volume Up). If you prepared the spare slot, the phone comes up in fastboot mode: `fastboot set_active <your Android slot>`, then `fastboot reboot`.

**If nothing appears on USB:** the kernel may not have booted, or the gadget may have failed. Hold Power ~10 s to recover. Then open an issue with the build's `kernel-manifest.json` and what the screen showed. (Without a working display or USB there is no log in Phase 1. A pstore/ramoops capture is planned.)

### Phones with broken buttons

* Fastboot mode is reachable without buttons: boot Android with USB debugging on, then `adb reboot bootloader`. `fastboot boot` itself needs no buttons.
* **Unlocking needs them:** `fastboot flashing unlock` asks for confirmation with the volume keys and Power. A phone with dead keys that is still locked cannot be unlocked this way.
* **Recovering from a hang needs Power:** without it, a frozen H3 Linux only ends when the battery runs flat, or with a `reboot` over telnet if the USB link still works. Prefer a phone with working buttons for first boots.

**Windows:** a "Remote NDIS Compatible Device" should bind automatically. The in-box `telnet` client may need to be enabled (*Windows features → Telnet Client*), or use PuTTY.

## 6. Persistent storage (Phase 2, needs your explicit decision)

The models (~25 GB) need a filesystem Linux can read. USB is device-mode only (no external drives), and Android's `userdata` is encrypted. The only partition large enough is **userdata, and repurposing it permanently erases Android's data partition**. H3 Linux will never do this automatically. Undo by formatting userdata from Android recovery or reflashing stock.

The tool is `h3-storage`, run in the H3 Linux shell (`telnet 172.16.42.1`):

```
h3-storage status     # shows the partition and whether it holds H3 data; changes nothing
h3-storage format     # ERASES userdata, makes ext4; asks you to type: erase userdata
h3-storage mount      # mounts it at /data
```

* `format` opens only the partition whose name is exactly `userdata`, refuses if it is mounted, and writes nothing unless the phrase `erase userdata` is typed (or passed with `--confirm`). `format f2fs` makes f2fs instead of ext4.
* `mount` accepts only a filesystem that `h3-storage format` made (label `h3data`), so Android's filesystem is never mounted or changed.
* At boot, H3 Linux mounts `/data` by itself only when that label is present. No boot script formats anything.
* Before you format: copy the partition backup (section 4) and your file backup somewhere safe. Status: format, mount, surviving a restart and an 8 GiB swap file confirmed on a OnePlus 6T (docs/PHASES.md); mounting automatically at boot is not yet confirmed.

### Wi-Fi (Phase 2, off by default, unverified on hardware)

```
h3-wifi start        # boots the modem processor, waits for wlan0
h3-wifi scan         # networks in range
h3-wifi join SSID    # asks for the passphrase
h3-wifi stop
```

* Wi-Fi on these phones runs through the modem processor. `h3-wifi` mounts the phone's own `modem` partition **read-only** to get the firmware (it is never copied or published), and runs `rmtfs -r`, which opens the calibration partitions (`modemst1`, `modemst2`, `fsg`, `fsc`) read-only and keeps the modem's writes in RAM.
* Starting the modem processor also starts the cellular baseband firmware. H3 Linux has no telephony software and never opens a mobile connection; remove the SIM if you want to be certain nothing registers.
* `WIFI=disabled` in `/etc/h3/h3.conf` is the default: the phone stays offline unless you run `h3-wifi start` or set `WIFI=enabled`.
* The shell, SSH and the report page listen on the USB link only, also after joining a network. Remote control over Wi-Fi is not built yet.

## 7. Restoring Android

* **After a temporary boot:** if you prepared the spare slot (section 5), switch back first: `fastboot set_active <your Android slot>`, then `fastboot reboot`. Optionally write the spare slot's `dtbo` back from your partition backup (`restore-partitions.cmd dtbo_a`). Without the slot preparation there is nothing to restore: just reboot.
* **From your partition backup** ("Save all partitions", step 4): put the phone in fastboot mode (`adb reboot bootloader`, or the key combination in step 5), then:

  | To restore | Windows | Linux / macOS |
  |---|---|---|
  | See what the backup holds | `scripts\windows\restore-partitions.cmd` | `python3 scripts/partitions.py list` |
  | The Android system, both slots | `scripts\windows\restore-partitions.cmd os` | `python3 scripts/partitions.py restore os` |
  | Chosen partitions | `… restore-partitions.cmd boot_a boot_b` | `… restore boot_a boot_b` |
  | IMEI / calibration partitions (only to repair them) | `… restore-partitions.cmd persist modemst1 modemst2 --critical` | `… restore persist modemst1 modemst2 --critical` |

  Add `--dry-run` to see what would be written first. Before writing anything, the tool checks each image against its SHA-256 and checks that the phone in fastboot mode has the serial number recorded in the backup. It then asks you to type `restore` (`restore critical` for device-unique or boot-firmware partitions). It never writes `userdata`. Afterwards: `fastboot reboot`. Some firmware partitions (e.g. `xbl`, `abl`) can only be written after `fastboot flashing unlock_critical`, and some not from fastboot at all. The tool reports any partition fastboot refused.
* **If boot/dtbo/vbmeta were changed** (only possible in later phases, never by Phase 1 tooling): `scripts/restore-device.sh restore` re-flashes the images it saved for the current slot, or restore them from the partition backup as above. Without a backup, flash the stock or LineageOS images for your exact build with `fastboot`, or use a full OxygenOS OTA package from recovery.
* **If the phone no longer reaches fastboot mode** (hard brick): OnePlus phones have an emergency download mode (EDL) that OnePlus's MSM Download Tool uses to reinstall stock firmware. That tool is not part of H3 Linux and erases the phone. Afterwards, the device-unique partitions can be put back from your backup with `--critical`.
* Relocking the bootloader (`fastboot flashing lock`) wipes data again. Only relock on fully stock, unmodified firmware.

## 8. Firmware for later phases

`H3_DEVICE=<device> scripts/extract-firmware.sh gpu` (7 Pro also: `modem`) copies the OEM-signed files listed in `device/<device>/firmware-manifest.json` (GPU zap shader, and for the 7 Pro the modem firmware) from your phone (Android, USB debugging; root may be needed for the modem files) into `./firmware/`. Build with `H3_FIRMWARE_DIR=./firmware` for a **local** image. These files are proprietary: never publish an image built with them.
