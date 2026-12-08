# Ubuntu Touch 24.04 (Noble) for Samsung Galaxy A70 (`a70q` / SM-A705FN)

> [!WARNING]
> **Disclaimer — Experimental Project Only**
>
> - I am **not a programmer/developer**. This project was created with the assistance of **AI under human supervision** and real-device testing.
> - Everything in this repository is provided **"AS-IS"**, strictly as an **experiment and test project** — it is **NOT intended for daily use**.
> - Flashing custom kernels, boot images, and rootfs carries inherent risks. **I take no responsibility** for bricked devices, data loss, hardware damage, security issues, or any other problems resulting from using this repository. Proceed at your own risk and always back up your data first.

Unofficial **Ubuntu Touch 24.04 (Noble)** port for the **Samsung Galaxy A70 (`SM-A705FN`, codename `a70q`, Snapdragon 675 / `sm6150`)**.

This repository contains:
- **Halium 11 port (Recommended)**: Linux **4.14.190** (`LineageOS/android_kernel_samsung_sm6150`, `lineage-21`) + Samsung stock Android 11 vendor (`A705FNXXU5DXD2`) + UBports Halium 11 GSI + Ubuntu Touch 24.04.
  - **Working**:
    - Kernel `4.14.190` + UBports AppArmor 4.14 backport (`af_unix`, `net`, `SO_PEERSEC`)
    - Lomiri UI + Display + Touchscreen (no touch-freeze bug; top bar shifted below the Infinity-U teardrop notch & rounded corners in portrait mode via `overlay/usr/share/lomiri/`)
    - Wi-Fi (`wlan0`/`swlan0`)
    - Bluetooth 5.0 (`bluebinder` + `hci0` via `CONFIG_BT_HCIVHCI=y`)
    - Full Audio (speaker, 3.5 mm headphones + mic, earpiece for calls, Bluetooth A2DP, volume keys, ringtones, Music app, video playback via 32-bit `vendor.audio-hal` + `audio.hidl_compat_v3.default.so` v3.0 `create_audio_patch` / `release_audio_patch` wrapper)
    - Front & Rear Cameras (photos, video recording with audio, and playback)
    - Cellular / SIM / RIL (`android.hardware.radio@1.4` via `OfonoPlugin: binder` + `overlay/halium11/binder.conf`, auto-APN provisioning, 4G LTE mobile data)
    - GPS / GNSS (`android.hardware.gnss@2.1-service-qti` in standalone offline mode via `scripts/patch-gps-conf.sh` + LXC `gps.conf` override)
    - Screen Brightness & Auto-Brightness (`repowerd` drop-in bind-mounting `panel0-backlight` over unused PM6150L WLED `backlight` + `overlay/usr/share/repowerd/device-configs/config-a70q.xml`)
    - Torch / Flashlight (`led:torch_0` + `led:switch_0` via `halium.yaml`, udev, and `tmpfiles.d`)
    - USB / Developer Mode (`usb-moded` configured with Samsung `0x04e8:0x6860` VID/PID, `pc_port`/`extcon3` cable detection, and `-f` fallback via `overlay/etc/default/usb-moded.d/` & `overlay/etc/usb-moded/`)
    - Global Privacy Kill-Switches for **Microphone** & **Camera** (synchronized in real time via GSettings `com.a70q.privacy` across the Lomiri Quick Settings top bar, the **Privacy Switches** app, and the `a70-privacy-toggle` CLI)
    - Vibration, Sensors / Screen rotation, Battery & Charging
  - **Known limitations**:
    - Under-display optical fingerprint sensor (`ISecBiometricsFingerprint@2.1`) is proprietary and not supported by Lomiri/`biometryd`.
    - **Bluetooth HFP microphone**: Bluetooth A2DP playback works, but microphones on modern HFP-only Bluetooth earbuds are not supported on Ubuntu Touch 24.04-1.x (upstream PulseAudio 16.1 lacks native HFP AG and UBports disables `oFono`'s `hfp_bluez5` plugin). Use a wired 3.5 mm headset (stereo output + mic both work natively).
    - **Factory reset with TWRP**: *Settings → Reset → Erase all data* reboots into recovery expecting UBports recovery (`ubuntu_command`), so TWRP ignores it. To factory-reset cleanly from TWRP **without** deleting Ubuntu Touch, remove only `/data/user-data`, `/data/system-data`, and `/data/android-data` (keep `/data/rootfs.img` and `/data/android-rootfs.img`).
- **Halium 9 port (Legacy)**: Based on the original Halium 9 port by `@ataberkozen` (`MacTavishAO` / [ubports-a70q](https://github.com/ubports-a70q)).

---

## Halium 11 + Linux 4.14.190 (Recommended)

### Upstream Components
- **Kernel**: [LineageOS/android_kernel_samsung_sm6150](https://github.com/LineageOS/android_kernel_samsung_sm6150) (`lineage-21`, Linux 4.14.190)
- **Android GSI**: UBports official Halium 11 `arm64` GSI (`halium_halium_arm64.tar.xz`)
- **Vendor / DTBO / Boot base**: Samsung stock Android 11 firmware (`SM-A705FN`, `A705FNXXU5DXD2`, U5 bootloader)
- **Rootfs**: Ubuntu Touch **`24.04-1.x`** (`arm64/android9plus`) — **exact tested release** (all overlays, including `overlay/usr/share/lomiri/`, are tested on `24.04-1.x`; newer releases such as `24.04-2.x` are not yet supported/tested)

### Key Fixes Applied for Halium 11 + Ubuntu Touch 24.04
1. **Kernel 4.14.190 fixes** ([patches/kernel-halium11/0001-sm6150-halium11-ubuntu-touch-24.04.patch](patches/kernel-halium11/0001-sm6150-halium11-ubuntu-touch-24.04.patch)):
   - `security/security.c`: fixed Samsung's `call_int_hook` bug where `security_integrity_current()` overwrote `RC = IRC` (`-EOPNOTSUPP`) with `0`, crashing `systemd-journald` in `put_cmsg()` (`SO_PASSSEC`).
   - `include/net/scm.h`: initialized `secdata = NULL; seclen = 0;` in `scm_passec`.
   - `fs/super.c`: fixed `mount_ns_option()` returning positive `EINVAL` without releasing the superblock when `systemd-hostnamed` mounts `procfs` with `hidepid=invisible`.
   - `init/initramfs.c`: forced `do_skip_initramfs = 0` so Samsung's stock Android 11 bootloader (`skip_initramfs`) does not bypass the Halium initrd.
   - **UBports AppArmor 4.14 backport** ([patches/kernel-halium11/0002-sm6150-apparmor-4.14-backport.patch](patches/kernel-halium11/0002-sm6150-apparmor-4.14-backport.patch)): adds `af_unix.c`, `net.c`, and `apparmor_socket_getpeersec_stream` (`SO_PEERSEC`), required by D-Bus `GetConnectionAppArmorSecurityContext` for `media-hub` (ringtones, music, video) and `camera-app`.
   - Kernel config ([scripts/build-kernel-halium11-docker.sh](scripts/build-kernel-halium11-docker.sh)): enabled `CONFIG_ANDROID_BINDERFS=y`, `CONFIG_BT_HCIVHCI=y` (required by `bluebinder` for `/dev/vhci`), `CONFIG_BT_RFCOMM=y`, `CONFIG_USB_CONFIGFS_RNDIS=y`, `CONFIG_USB_CONFIGFS_ECM=y`, `CONFIG_POSIX_MQUEUE=y`, `CONFIG_CRYPTO_USER_API_HASH=y`, namespaces, cgroups (`CGROUP_PIDS`, `CGROUP_BPF`), `FANOTIFY`, `OVERLAY_FS`, `SQUASHFS`, and AppArmor as default LSM.
5. **Audio (32-bit Samsung Audio HAL 6.0 bridge with API v3.0 `create_audio_patch`)**:
   - Samsung stock Android 11 ships `audio.primary.sm6150.so` as **32-bit only** (`/vendor/lib/hw/`), while `/vendor/lib64/hw/audio.primary.default.so` is a stub.
   - Halium 11 GSI's `audio.hidl_compat.default.so` only exposes `AUDIO_DEVICE_API_VERSION_2_0` without `create_audio_patch` / `release_audio_patch`, causing Android 11 Audio HAL 6.0 to ignore legacy `routing=` parameters and keep all output stuck on the speaker.
   - Re-enable `vendor.audio-hal` via [overlay/halium11/init.disabled.rc](overlay/halium11/init.disabled.rc), compile the lightweight Bionic v3.0 proxy wrapper [scripts/audio-hidl-compat-v3.c](scripts/audio-hidl-compat-v3.c) ([scripts/build-audio-hidl-compat.sh](scripts/build-audio-hidl-compat.sh)) wiring `create_audio_patch` / `release_audio_patch` directly to `DeviceHalInterface`, and bind-mount `/usr/lib/a70-audio/audio.hidl_compat_v3.default.so` over `/vendor/lib64/hw/audio.primary.default.so` via [overlay/halium11/a70-audio-hidl-compat.service](overlay/halium11/a70-audio-hidl-compat.service). This enables native routing for **speaker, 3.5 mm headphones + mic, earpiece (calls), and Bluetooth A2DP**.
2. **Initramfs `init=/sbin/init` override** ([scripts/patch-initrd.sh](scripts/patch-initrd.sh)):
   - Samsung's bootloader appends `init=/init`, which would invoke UBports' `jumpercable` script instead of `systemd`. Forcing `init=/sbin/init` boots `systemd` cleanly.
3. **LXC Android container overrides** ([overlay/halium11/lxc-android-config.append](overlay/halium11/lxc-android-config.append)):
   - Bind-mount `/dev/null` over `vendor/etc/init/hw/init.qcom.usb.rc` to prevent a kernel panic in `alloc_inst_mtp_ptp` caused by Android USB init conflicting with Ubuntu Touch `usb-moded`.
   - Binary-patch stock `/vendor/bin/vndservicemanager` ([scripts/patch-vndservicemanager.py](scripts/patch-vndservicemanager.py)) at 5 ARM64 SELinux call sites (`mov w0, #0`) and bind-mount it over `vendor/bin/vndservicemanager`. This preserves the native `"VNDR"` binder parcel protocol required by `vendor.hwcomposer-2-4` / `display.qservice` on `/dev/vndbinder` while running with `selinux=0`.
4. **Boot image load addresses & console** ([scripts/repack-boot.py](scripts/repack-boot.py)):
   - Stock Android 11 system-as-root `boot.img` has `ramdisk_addr = 0x0` and `console=null`; `repack-boot.py` sets `ramdisk_addr = 0x02000000` (and supports `--second-addr 0x00f00000`) and replaces `console=null` with `console=tty0` so `run-init` does not fail with `opening console: No such device`.

### Quick Start (Recommended — All-in-One Installer)

You do **not** need to run the manual build steps below. With your Galaxy A70 booted into **TWRP** (on Samsung stock Android 11 vendor) and connected via USB, simply run:

```bash
./scripts/install-a70-halium11.sh
```

| Host OS | Script | Requirements | Status |
| --- | --- | --- | --- |
| **Linux (`x86_64`)** | `./scripts/install-a70-halium11.sh` | `adb`, `curl`, `python3`, `fakeroot`, `e2fsprogs`, `docker` | **Tested end-to-end** ✅ |
| **macOS** | `./scripts/install-a70-halium11.sh` | Docker Desktop + Homebrew `android-platform-tools` (`adb`) | **Experimental / Untested** ⚠️ |
| **Windows (`x86_64`)** | `.\scripts\install-a70-halium11.ps1` | Docker Desktop + Android Platform Tools (`adb.exe`) + Samsung USB Drivers | **Experimental / Untested** ⚠️ |

> [!NOTE]
> The **macOS** and **Windows PowerShell** paths delegate `rootfs.img` / `initrd` / kernel builds to Docker (`scripts/build-rootfs-halium11-docker.sh`), and have **not** been tested on real macOS or Windows machines — use at your own risk (on Windows, WSL2 + the Linux script is an alternative).

The all-in-one script automatically handles everything:
- `--install` / `-Install`: detects Android/TWRP (shows bootloader unlock / Developer Mode / TWRP instructions if not detected), backs up `boot`/`dtbo` from the phone, pulls & patches `vndservicemanager` and `gps.conf` directly from `/vendor`, downloads the Halium 11 GSI, compiles the patched kernel, repacks `halium-boot-h11.img`, builds `24.04-1.x` `rootfs.img`, flashes `boot`, and pushes `android-rootfs.img` + `rootfs.img`.
- `--wipe` / `-Wipe`: safe factory reset from TWRP keeping `rootfs.img` and `android-rootfs.img`.
- `--get-heimdall` / `-GetHeimdall`: downloads prebuilt Grimler/Heimdall from GitHub Releases (`heimdall-v1`) for flashing TWRP.
- `--guide` / `-Guide`: prints the Bootloader Unlock / Developer Mode / TWRP guide.

### Optional — Full-Disk Encryption (LUKS2 AES-256-XTS + Argon2id + `unl0kr` touch keyboard)
- Even if you choose **"No boot passphrase now"** during `./scripts/install-a70-halium11.sh`, `userdata` is **transparently pre-encrypted** with **LUKS2 (`aes-xts-plain64`, 512-bit, SHA-256, Argon2id)** using an open default key so the phone boots silently with zero password prompt — and lets you enable a real secret boot passphrase **anytime later with ZERO data loss**!
- Enable passphrase protection (in-place with zero data loss if pre-encrypted, or full encrypted install from unencrypted ext4):
  ```bash
  ./scripts/encrypt-userdata-twrp.sh it
  ```
- Manage encrypted `/data` from TWRP (or offline without a PC via `/cache/a70-luks` in TWRP Terminal):
  ```bash
  ./scripts/twrp-luks-open.sh                      # Unlock & mount /data in TWRP (auto-opens if pre-encrypted)
  ./scripts/twrp-luks-open.sh --close              # Unmount & lock /data
  ./scripts/twrp-luks-open.sh --enable-encryption  # Set a secret boot passphrase in-place (ZERO data loss)
  ./scripts/twrp-luks-open.sh --disable-encryption # Switch back to silent transparent boot (ZERO data loss)
  ./scripts/twrp-luks-open.sh --change-key         # Change passphrase safely (keeps all data)
  ./scripts/twrp-luks-open.sh --factory-reset      # Safe factory reset (keeps OS & encryption)
  ./scripts/twrp-luks-open.sh --erase              # Destroy all LUKS2 keys + header (crypto-shred)
  ./scripts/twrp-luks-open.sh --install-offline    # Install /cache/a70-luks for TWRP without PC
  ```

### Manual / Advanced Build Steps (Optional)
*(Only needed if you want to run each build step manually instead of using `./scripts/install-a70-halium11.sh`.)*
1. **Build the patched Linux 4.14.190 kernel**:
   ```bash
   ./scripts/build-kernel-halium11-docker.sh
   ```
2. **Patch the Halium initrd (`init=/sbin/init`)**:
   ```bash
   ./scripts/patch-initrd.sh build-halium11
   ```
3. **Pull stock `boot.img`, `vndservicemanager`, and `gps.conf` from your phone in TWRP**:
   ```bash
   mkdir -p build-halium11/stock-a11
   adb shell "dd if=/dev/block/bootdevice/by-name/boot of=/tmp/boot.img bs=4194304"
   adb pull /tmp/boot.img build-halium11/stock-a11/boot.img
   adb shell "rm -f /tmp/boot.img && mount /vendor 2>/dev/null || true"
   adb pull /vendor/bin/vndservicemanager build-halium11/vndservicemanager.orig
   adb pull /vendor/etc/gps.conf build-halium11/gps.conf.orig
   ```
4. **Repack `halium-boot-h11.img`**:
   ```bash
   python3 ./scripts/repack-boot.py \
     --orig build-halium11/stock-a11/boot.img \
     --kernel build-halium11/kernel-out/arch/arm64/boot/Image.gz-dtb \
     --ramdisk build-halium11/initrd-24.04-fixed.img \
     --ramdisk-addr 0x02000000 \
     --second-addr 0x00f00000 \
     --cmdline-add "loop.max_part=7" \
     --cmdline-add "selinux=0" \
     --cmdline-add "apparmor=1" \
     --cmdline-add "security=apparmor" \
     --out build-halium11/halium-boot-h11.img
   ```
5. **Patch `/vendor/bin/vndservicemanager` and `/vendor/etc/gps.conf`**:
   ```bash
   python3 ./scripts/patch-vndservicemanager.py \
     --in build-halium11/vndservicemanager.orig \
     --out build-halium11/vndservicemanager.patched

   ./scripts/patch-gps-conf.sh \
     build-halium11/gps.conf.orig \
     build-halium11/gps.conf.patched
   ```
6. **Build the complete `24.04-1.x` `rootfs.img`** (applies all Halium 11 overlays automatically):
   ```bash
   fakeroot ./scripts/build-rootfs-halium11.sh 24.04-1.x
   ```

---

## Halium 9 (Legacy)

Upstream references:
- Original XDA thread: `[ROM][ALPHA][UBports] Ubuntu Touch for Galaxy A70` (`4397397`)
- [ubports-a70q/android_kernel_samsung_a70q](https://github.com/ubports-a70q/android_kernel_samsung_a70q) (`lineage-16.0`)
- [ubports-a70q/android_device_samsung_a70q](https://github.com/ubports-a70q/android_device_samsung_a70q) (`halium-9`)

Legacy Halium 9 build scripts remain available:
- Kernel patch: [patches/kernel/0001-a70q-ubuntu-touch-24.04-fixes.patch](patches/kernel/0001-a70q-ubuntu-touch-24.04-fixes.patch)
- Build kernel: `./scripts/build-kernel-docker.sh`
- Build rootfs: `fakeroot ./scripts/build-rootfs.sh 24.04-2.x`
- Flash via TWRP: `./scripts/flash-twrp.sh`

## Repository Layout
- `patches/kernel-halium11/` — Linux 4.14.190 patch against `LineageOS/android_kernel_samsung_sm6150`
- `patches/kernel/` — Legacy Halium 9 kernel patch
- `overlay/` — Device overlays (`halium.yaml`, `70-android.rules`, `android.conf`, `halium11/lxc-android-config.append`, Lomiri notch/USB/repowerd configs)
- `scripts/` — Reproducible Docker kernel builds, initrd/LUKS2/vndservicemanager patchers, boot repacker, rootfs builder, and TWRP installer/LUKS2 management scripts (all `.sh` scripts support `-h` / `--help`)

---

## Credits & Acknowledgements

This project was only possible thanks to the hard work, open-source code, and infrastructure of the following developers and communities:

- **Original Samsung Galaxy A70 (`a70q`) Ubuntu Touch Port** (`@ataberkozen` / `MacTavishAO`):
  - [github.com/ubports-a70q](https://github.com/ubports-a70q)
  - [ubports-a70q/android_device_samsung_a70q](https://github.com/ubports-a70q/android_device_samsung_a70q)
  - [ubports-a70q/android_kernel_samsung_a70q](https://github.com/ubports-a70q/android_kernel_samsung_a70q)
  - Original XDA thread: `[ROM][ALPHA][UBports] Ubuntu Touch for Galaxy A70` (`4397397`)
- **UBports / Ubuntu Touch Team**:
  - [github.com/ubports](https://github.com/ubports) & [gitlab.com/ubports](https://gitlab.com/ubports) — Ubuntu Touch `24.04-1.x` rootfs, Lomiri UI, Halium 11 `arm64` GSI (`ci.ubports.com`), and the UBports AppArmor 4.14 kernel backport
- **Halium Project**:
  - [github.com/Halium](https://github.com/Halium) & [Halium/initramfs-tools-halium](https://github.com/Halium/initramfs-tools-halium) — Halium 11 layer, LXC Android container integration, and `dynparts` `arm64` initrd
- **LineageOS (`sm6150` / Galaxy A70 Kernel)**:
  - [LineageOS/android_kernel_samsung_sm6150](https://github.com/LineageOS/android_kernel_samsung_sm6150) (`lineage-21`, Linux 4.14.190) — base kernel source for Snapdragon 675 / Samsung Galaxy A70 (`a70q`)
- **Heimdall (Samsung Download Mode Flasher)**:
  - [Grimler / Heimdall](https://git.sr.ht/~grimler/Heimdall) — maintained Heimdall fork (MIT License) used for our prebuilt `heimdall-v1` release
  - [Benjamin-Dobell / Heimdall](https://github.com/Benjamin-Dobell/Heimdall) — original Heimdall project
  - [libusb](https://github.com/libusb/libusb) — USB library statically linked into the Windows Heimdall build
- **Full-Disk Encryption (`unl0kr`, `cryptsetup`, Alpine Linux)**:
  - [postmarketOS / buffybox (`unl0kr`)](https://gitlab.postmarketos.org/postmarketOS/buffybox) — on-screen touch keyboard for LUKS2 boot unlock
  - [cryptsetup](https://gitlab.com/cryptsetup/cryptsetup) — LUKS2 AES-256-XTS + Argon2id full-disk encryption
  - [Alpine Linux](https://alpinelinux.org/) — lightweight `aarch64` musl packages bundled in `initrd` and `/cache/a70-luks`
- **TWRP (Team Win Recovery Project)**:
  - [TeamWin/android_bootable_recovery](https://github.com/TeamWin/android_bootable_recovery) — custom recovery used for installation, backups, and offline LUKS2 management
