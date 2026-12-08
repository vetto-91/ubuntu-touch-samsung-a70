<#
.SYNOPSIS
    EXPERIMENTAL / UNTESTED Windows PowerShell installer & safe factory-reset tool
    for Ubuntu Touch 24.04-1.x (Halium 11) on Samsung Galaxy A70 (SM-A705FN / a70q).

.DESCRIPTION
    WARNING: This Windows script has NOT been tested on real Windows hardware.
    It is provided AS-IS for experimental use only.

    Requirements on Windows:
      - Android Platform Tools (adb.exe in PATH)
      - Docker Desktop (for building kernel, initrd, and ext4 rootfs.img)
      - Samsung USB Drivers (and Zadig WinUSB driver if using heimdall.exe)

.EXAMPLE
    .\scripts\install-a70-halium11.ps1
    .\scripts\install-a70-halium11.ps1 -Install
    .\scripts\install-a70-halium11.ps1 -Wipe
    .\scripts\install-a70-halium11.ps1 -GetHeimdall
    .\scripts\install-a70-halium11.ps1 -Guide
#>

param(
    [switch]$Install,
    [switch]$Wipe,
    [switch]$GetHeimdall,
    [switch]$Guide
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$H11Build = Join-Path $RepoRoot "build-halium11"
$BackupsDir = Join-Path $RepoRoot "backups"
$ToolsDir = Join-Path $RepoRoot "build-tools"
$Release = "24.04-1.x"
$RootfsImg = Join-Path $RepoRoot "build-$Release\rootfs.img"
$Halium11GsiUrl = "https://ci.ubports.com/job/UBportsCommunityPortsJenkinsCI/job/ubports%252Fporting%252Fcommunity-ports%252Fjenkins-ci%252Fgeneric_arm64/job/halium-11.0/lastSuccessfulBuild/artifact/halium_halium_arm64.tar.xz"
$HeimdallWinUrl = "https://github.com/vetto-91/ubuntu-touch-samsung-a70/releases/download/heimdall-v1/heimdall-windows-x86_64.zip"

$BootDev = "/dev/block/bootdevice/by-name/boot"
$DtboDev = "/dev/block/bootdevice/by-name/dtbo"

function Show-Disclaimer {
    Write-Host ""
    Write-Host "========================================================================" -ForegroundColor Yellow
    Write-Host " WARNING: EXPERIMENTAL / UNTESTED WINDOWS SCRIPT" -ForegroundColor Yellow
    Write-Host " This PowerShell script has NOT been tested on real Windows hardware." -ForegroundColor Yellow
    Write-Host " Only Linux x86_64 has been tested end-to-end. Proceed at your own risk." -ForegroundColor Yellow
    Write-Host "========================================================================" -ForegroundColor Yellow
    Write-Host ""
}

function Show-Guide {
    @"
========================================================================
 Samsung Galaxy A70 (SM-A705FN / a70q) — Windows Setup Guide
========================================================================

1) PREREQUISITES ON WINDOWS
   - Install Android Platform Tools (adb.exe in PATH):
       https://developer.android.com/tools/releases/platform-tools
   - Install Docker Desktop (Linux containers enabled):
       https://www.docker.com/products/docker-desktop/
   - Install Samsung USB Drivers (for ADB / Odin).

2) STOCK FIRMWARE REQUIREMENT
   - Your phone MUST be on Samsung stock Android 11 vendor
     (tested on A705FNXXU5DXD2 / U5 bootloader).

3) ENABLE DEVELOPER MODE & OEM UNLOCKING (on Android)
   - Settings -> About phone -> Software information -> tap Build number 7 times.
   - Settings -> Developer options -> enable "OEM unlocking" and "USB debugging".

4) UNLOCK BOOTLOADER (WARNING: ERASES ALL ANDROID DATA!)
   - Power off -> hold Vol+ + Vol- while plugging USB -> Download Mode.
   - Long-press Vol+ -> Device Unlock Mode -> press Vol+ to confirm.

5) FLASH & BOOT TWRP RECOVERY
   - Flash a compatible TWRP image for a70q via Odin3 (or heimdall.exe via
     option [4] of this script; note heimdall.exe requires Zadig WinUSB driver).
   - Boot directly into TWRP: connect USB, hold Vol+ + Power until Samsung logo,
     then keep holding Vol+ until TWRP loads.

6) SAFE FACTORY RESET LATER
   - NEVER use TWRP's "Wipe -> Data" if you want to keep Ubuntu Touch.
   - Use option [2] ("Safe Factory Reset") of this script instead.
========================================================================
"@ | Write-Host
}

function Require-Tool([string]$Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required tool '$Name' was not found in PATH. Please install it first."
    }
}

function Wait-ForTwarp {
    while ($true) {
        $lines = & adb devices | Select-Object -Skip 1
        $state = ""
        foreach ($line in $lines) {
            if ($line -match "^\S+\s+(\S+)$") {
                $state = $Matches[1]
                break
            }
        }

        switch ($state) {
            "recovery" {
                Write-Host ">>> Detected device in TWRP recovery."
                return
            }
            "device" {
                & adb shell "[ -d /home/phablet ]" 2>$null
                if ($LASTEXITCODE -eq 0) {
                    Write-Host ">>> Detected device booted in Ubuntu Touch (ADB active)."
                    $ans = Read-Host "Attempt to reboot into TWRP recovery via ADB? [Y/n]"
                    if ([string]::IsNullOrWhiteSpace($ans) -or $ans -match "^[Yy]$") {
                        Write-Host ">>> Trying 'sudo reboot recovery' via ADB (enter your phone PIN/passphrase if prompted)..."
                        & adb shell -t "sudo reboot recovery"
                        if ($LASTEXITCODE -ne 0) {
                            Write-Host ""
                            Write-Host ">>> ADB cannot reboot Ubuntu Touch directly (adbd runs unprivileged)."
                            Write-Host "    To enter TWRP, do ONE of the following on the phone:"
                            Write-Host "      1) Open the Terminal app on the phone and run:"
                            Write-Host "           sudo reboot recovery"
                            Write-Host "      2) Or power off and hold Vol+ + Power while connected via USB."
                            Write-Host ""
                        } else {
                            Write-Host ">>> Waiting for TWRP recovery..."
                            Start-Sleep -Seconds 6
                            continue
                        }
                    }
                } else {
                    Write-Host ">>> Detected device booted in Android (USB debugging active)."
                    $ans = Read-Host "Reboot device into TWRP recovery now? [Y/n]"
                    if ([string]::IsNullOrWhiteSpace($ans) -or $ans -match "^[Yy]$") {
                        & adb reboot recovery
                        Write-Host ">>> Waiting for TWRP recovery..."
                        Start-Sleep -Seconds 6
                        continue
                    }
                }
            }
            "unauthorized" {
                Write-Host ">>> Device detected, but USB debugging is UNAUTHORIZED."
                Write-Host "    Accept the 'Allow USB debugging?' prompt on your phone screen."
            }
            default {
                Write-Host ">>> No device detected in TWRP recovery via ADB."
                Write-Host "    Connect the phone via USB and boot into TWRP."
                $showG = Read-Host "Show Bootloader Unlock / Developer Mode / TWRP guide? [y/N]"
                if ($showG -match "^[Yy]$") {
                    Show-Guide
                }
            }
        }
        Read-Host "Press ENTER to re-check ADB (or Ctrl+C to abort)" | Out-Null
    }
}

function Backup-Partitions {
    New-Item -ItemType Directory -Force -Path $BackupsDir | Out-Null
    $bootBak = Join-Path $BackupsDir "boot.img"
    $dtboBak = Join-Path $BackupsDir "dtbo.img"

    if (-not (Test-Path $bootBak)) {
        Write-Host ">>> Backing up current boot partition to backups\boot.img..."
        & adb shell "dd if=$BootDev of=/tmp/boot_bak.img bs=4194304"
        & adb pull /tmp/boot_bak.img $bootBak
        & adb shell "rm -f /tmp/boot_bak.img"
    } else {
        Write-Host ">>> Backup backups\boot.img already exists (keeping original)."
    }

    if (-not (Test-Path $dtboBak)) {
        Write-Host ">>> Backing up current dtbo partition to backups\dtbo.img..."
        & adb shell "dd if=$DtboDev of=/tmp/dtbo_bak.img bs=4194304"
        & adb pull /tmp/dtbo_bak.img $dtboBak
        & adb shell "rm -f /tmp/dtbo_bak.img"
    } else {
        Write-Host ">>> Backup backups\dtbo.img already exists (keeping original)."
    }
}

function Invoke-GetHeimdall {
    New-Item -ItemType Directory -Force -Path $ToolsDir | Out-Null
    $zipPath = Join-Path $ToolsDir "heimdall-windows-x86_64.zip"
    Write-Host ">>> Downloading prebuilt static Grimler/Heimdall (heimdall-windows-x86_64.zip)..."
    Invoke-WebRequest -Uri $HeimdallWinUrl -OutFile $zipPath
    Expand-Archive -Path $zipPath -DestinationPath $ToolsDir -Force
    Remove-Item -Force $zipPath

    $exePath = Join-Path $ToolsDir "heimdall-windows-x86_64\heimdall.exe"
    Write-Host ">>> Heimdall ready at: $exePath"
    & $exePath version
    Write-Host ""
    Write-Host "To flash TWRP from Download Mode (requires Zadig WinUSB driver on Windows):"
    Write-Host "  `"$exePath`" flash --RECOVERY C:\path\to\twrp-a70q.img --no-reboot"
}

function Invoke-Install {
    Require-Tool "adb"
    Require-Tool "docker"

    Write-Host "=== Ubuntu Touch $Release (Halium 11) — Full Install / Reinstall (Windows) ==="
    Wait-ForTwarp
    Backup-Partitions

    New-Item -ItemType Directory -Force -Path $H11Build | Out-Null

    Write-Host ">>> Pulling /vendor/bin/vndservicemanager and /vendor/etc/gps.conf from phone..."
    & adb shell "mount /vendor 2>/dev/null || true"
    $vndOrig = Join-Path $H11Build "vndservicemanager.orig"
    $gpsOrig = Join-Path $H11Build "gps.conf.orig"
    if (-not (Test-Path (Join-Path $H11Build "vndservicemanager.patched"))) {
        & adb pull /vendor/bin/vndservicemanager $vndOrig
    }
    if (-not (Test-Path (Join-Path $H11Build "gps.conf.patched"))) {
        & adb pull /vendor/etc/gps.conf $gpsOrig
    }

    Write-Host ">>> Building kernel, initrd, vendor overrides, Halium 11 GSI, and rootfs.img inside Docker..."
    Write-Host "    (First run compiles Linux 4.14.190 and may take 20-40 minutes.)"
    & docker run --rm -v "${RepoRoot}:/work" -w /work ubuntu:24.04 bash -euo pipefail -c @"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates cpio curl e2fsprogs fakeroot git gzip python3 tar xz-utils

if [ ! -f /work/build-halium11/android-rootfs.img ]; then
  if [ ! -f /work/build-halium11/halium11_arm64.tar.xz ]; then
    curl -fSL -o /work/build-halium11/halium11_arm64.tar.xz '$Halium11GsiUrl'
  fi
  tar -xJf /work/build-halium11/halium11_arm64.tar.xz -O system/var/lib/lxc/android/android-rootfs.img > /work/build-halium11/android-rootfs.img
fi

if [ ! -f /work/build-halium11/vndservicemanager.patched ]; then
  python3 /work/scripts/patch-vndservicemanager.py \
    --in /work/build-halium11/vndservicemanager.orig \
    --out /work/build-halium11/vndservicemanager.patched
fi

if [ ! -f /work/build-halium11/gps.conf.patched ]; then
  /work/scripts/patch-gps-conf.sh \
    /work/build-halium11/gps.conf.orig \
    /work/build-halium11/gps.conf.patched
fi

if [ ! -f /work/build-halium11/initrd-24.04-fixed.img ]; then
  /work/scripts/patch-initrd.sh /work/build-halium11
fi

if [ ! -f /work/build-$Release/rootfs.img ]; then
  /work/scripts/build-rootfs-halium11.sh '$Release'
fi
"@

    $kernelImg = Join-Path $H11Build "kernel-out\arch\arm64\boot\Image.gz-dtb"
    $bootOut = Join-Path $H11Build "halium-boot-h11.img"
    if (-not (Test-Path $bootOut)) {
        if (-not (Test-Path $kernelImg)) {
            Write-Host ">>> Building patched Linux 4.14.190 kernel in Docker (ubuntu:20.04)..."
            & docker run --rm -v "${RepoRoot}:/work" -w /work ubuntu:20.04 bash -euo pipefail -c @"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends bc bison build-essential ca-certificates curl flex git kmod libelf-dev libssl-dev libtinfo5 python2 python3 xz-utils
ln -sf /usr/bin/python2 /usr/bin/python
if [ ! -d /work/build-halium11/kernel-sm6150 ]; then
  git clone --depth 1 -b lineage-21 https://github.com/LineageOS/android_kernel_samsung_sm6150.git /work/build-halium11/kernel-sm6150
fi
for p in /work/patches/kernel-halium11/*.patch; do
  if git -C /work/build-halium11/kernel-sm6150 apply --check "\$p" 2>/dev/null; then
    git -C /work/build-halium11/kernel-sm6150 apply "\$p"
  fi
done
TC=/work/build-halium11/toolchain
mkdir -p "\$TC/gcc64" "\$TC/clang-r383902"
if [ ! -x "\$TC/gcc64/bin/aarch64-linux-android-gcc" ]; then
  curl -sSL "https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/+archive/pie-gsi.tar.gz" | tar -xz -C "\$TC/gcc64"
fi
if [ ! -x "\$TC/clang-r383902/bin/clang" ]; then
  curl -sSL "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/android11-gsi/clang-r383902.tar.gz" | tar -xz -C "\$TC/clang-r383902"
fi
export PATH="\$TC/clang-r383902/bin:\$TC/gcc64/bin:\$PATH"
export ARCH=arm64 SUBARCH=arm64 CROSS_COMPILE=aarch64-linux-android- CLANG_TRIPLE=aarch64-linux-gnu- CC=clang
KSRC=/work/build-halium11/kernel-sm6150
KOUT=/work/build-halium11/kernel-out
mkdir -p "\$KOUT"
make -C "\$KSRC" O="\$KOUT" a70q_defconfig
"\$KSRC/scripts/config" --file "\$KOUT/.config" \
  -e SYSVIPC -e NAMESPACES -e UTS_NS -e IPC_NS -e USER_NS -e PID_NS -e NET_NS \
  -e CGROUPS -e CGROUP_PIDS -e CGROUP_DEVICE -e CGROUP_FREEZER -e CGROUP_BPF -e BPF_SYSCALL -e MEMCG \
  -e DEVTMPFS -e DEVTMPFS_MOUNT -e TMPFS_POSIX_ACL -e TMPFS_XATTR -e FANOTIFY -e FANOTIFY_ACCESS_PERMISSIONS -e FHANDLE \
  -e VT -e VT_CONSOLE -e OVERLAY_FS -e SQUASHFS -e ANDROID_BINDERFS -e BT_RFCOMM -e BT_RFCOMM_TTY -e BT_HCIVHCI \
  -e USB_CONFIGFS_RNDIS -e USB_CONFIGFS_ECM -e POSIX_MQUEUE -e CRYPTO_USER_API_HASH \
  -e SECURITY_APPARMOR -e SECURITY_APPARMOR_HASH -e SECURITY_APPARMOR_HASH_DEFAULT -e DEFAULT_SECURITY_APPARMOR \
  -d DEFAULT_SECURITY_SELINUX --set-val SECURITY_APPARMOR_BOOTPARAM_VALUE 1 --set-str DEFAULT_SECURITY "apparmor" \
  --set-str ANDROID_BINDER_DEVICES "binder,hwbinder,vndbinder,anbox-binder,anbox-hwbinder,anbox-vndbinder"
make -C "\$KSRC" O="\$KOUT" olddefconfig
make -C "\$KSRC" O="\$KOUT" -j"\$(nproc)" CC=clang CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-android- Image.gz-dtb
"@
        }

        Write-Host ">>> Repacking Halium 11 boot image inside Docker..."
        & docker run --rm -v "${RepoRoot}:/work" -w /work python:3-slim python3 /work/scripts/repack-boot.py `
            --orig /work/backups/boot.img `
            --kernel /work/build-halium11/kernel-out/arch/arm64/boot/Image.gz-dtb `
            --ramdisk /work/build-halium11/initrd-24.04-fixed.img `
            --ramdisk-addr 0x02000000 `
            --second-addr 0x00f00000 `
            --cmdline-add "loop.max_part=7" `
            --cmdline-add "selinux=0" `
            --cmdline-add "apparmor=1" `
            --cmdline-add "security=apparmor" `
            --out /work/build-halium11/halium-boot-h11.img
    }

    $androidImg = Join-Path $H11Build "android-rootfs.img"

    Write-Host ""
    Write-Host "Ready to flash:"
    Write-Host "  - Boot image:    $bootOut -> $BootDev"
    Write-Host "  - Android GSI:   $androidImg -> /data/android-rootfs.img"
    Write-Host "  - Ubuntu rootfs: $RootfsImg -> /data/rootfs.img"
    Write-Host ""

    $doWipeData = Read-Host "Also wipe existing Ubuntu Touch user/system data for a clean install? [Y/n]"
    $confirm = Read-Host "Type YES to start flashing (experimental, proceed at your own risk)"
    if ($confirm -ne "YES") {
        Write-Host "Aborted."
        exit 1
    }

    Write-Host ">>> Flashing Halium 11 boot image..."
    & adb push $bootOut /tmp/halium-boot.img
    & adb shell "dd if=/tmp/halium-boot.img of=$BootDev bs=4194304 && rm -f /tmp/halium-boot.img && sync"

    if ([string]::IsNullOrWhiteSpace($doWipeData) -or $doWipeData -match "^[Yy]$") {
        Write-Host ">>> Cleaning previous Ubuntu Touch user/system data..."
        & adb shell "rm -rf /data/user-data /data/system-data /data/android-data /cache/recovery"
    }

    Write-Host ">>> Pushing android-rootfs.img to /data/..."
    & adb push $androidImg /data/android-rootfs.img

    Write-Host ">>> Pushing rootfs.img ($Release) to /data/..."
    & adb push $RootfsImg /data/rootfs.img

    & adb shell "sync && ls -lh /data/rootfs.img /data/android-rootfs.img"
    Write-Host ">>> Install complete! Rebooting into Ubuntu Touch $Release..."
    & adb reboot
}

function Invoke-Wipe {
    Require-Tool "adb"

    Write-Host "=== Ubuntu Touch $Release — Safe Factory Reset (via TWRP) ==="
    Write-Host "Deletes ONLY /data/user-data, /data/system-data, /data/android-data"
    Write-Host "and KEEPS /data/rootfs.img and /data/android-rootfs.img intact."
    Write-Host ""
    Wait-ForTwarp

    & adb shell "[ -f /data/rootfs.img ] && [ -f /data/android-rootfs.img ]"
    if ($LASTEXITCODE -ne 0) {
        throw "/data/rootfs.img or /data/android-rootfs.img is missing. Run option [1] (Full Install) instead."
    }

    $confirm = Read-Host "Type YES to erase all Ubuntu Touch user data and reboot"
    if ($confirm -ne "YES") {
        Write-Host "Aborted."
        exit 1
    }

    Write-Host ">>> Wiping Ubuntu Touch user/system/android data..."
    & adb shell "rm -rf /data/user-data /data/system-data /data/android-data /cache/recovery && sync"
    Write-Host ">>> Factory reset complete! Rebooting into Ubuntu Touch welcome wizard..."
    & adb reboot
}

Show-Disclaimer

if ($Install) {
    Invoke-Install
} elseif ($Wipe) {
    Invoke-Wipe
} elseif ($GetHeimdall) {
    Invoke-GetHeimdall
} elseif ($Guide) {
    Show-Guide
} else {
    Write-Host "================================================================"
    Write-Host " Ubuntu Touch $Release (Halium 11) — Samsung Galaxy A70 (a70q)"
    Write-Host "================================================================"
    Write-Host "  1) Full Install / Reinstall Ubuntu Touch $Release (via TWRP)"
    Write-Host "  2) Safe Factory Reset / Wipe user data (keeps Ubuntu Touch OS)"
    Write-Host "  3) Show Bootloader Unlock, Developer Mode & TWRP Guide"
    Write-Host "  4) Download prebuilt static heimdall.exe (for flashing TWRP)"
    Write-Host "  q) Quit"
    Write-Host ""
    $choice = Read-Host "Select an option [1/2/3/4/q]"
    switch ($choice) {
        "1" { Invoke-Install }
        "2" { Invoke-Wipe }
        "3" { Show-Guide }
        "4" { Invoke-GetHeimdall }
        { $_ -match "^[Qq]$" } { exit 0 }
        default { throw "Invalid option." }
    }
}
