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
$UserdataDev = "/dev/block/bootdevice/by-name/userdata"
$LuksMapper = "ut_data"
$DefaultOpenKey = "a70q-unlocked"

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

function New-RandomPassphrase([int]$Length = 10) {
    $alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"
    $bytes = New-Object byte[] $Length
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    $chars = for ($i = 0; $i -lt $Length; $i++) { $alphabet[$bytes[$i] % $alphabet.Length] }
    return (-join $chars)
}

function Write-Utf8NoBomLF([string]$Path, [string]$Content) {
    $lf = $Content -replace "`r`n", "`n"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $lf, $utf8NoBom)
}

function Install-OfflineLuksManager([string]$BundleDir) {
    Write-Host ">>> Installing standalone /cache/a70-luks tool (usable in TWRP Terminal without a PC)..."
    & adb shell "mount /cache 2>/dev/null || true; rm -rf /cache/a70-luks-bin && mkdir -p /cache/a70-luks-bin"
    & adb push (Join-Path $BundleDir "lib") /cache/a70-luks-bin/lib | Out-Null
    & adb push (Join-Path $BundleDir "usr\lib") /cache/a70-luks-bin/usrlib | Out-Null
    & adb push (Join-Path $BundleDir "sbin\cryptsetup") /cache/a70-luks-bin/cryptsetup | Out-Null

    $offlineScript = @'
#!/sbin/sh
set -eu
DEV="/dev/block/bootdevice/by-name/userdata"
MAPPER="ut_data"
OPEN_KEY="a70q-unlocked"
CS="/cache/a70-luks-bin/lib/ld-musl-aarch64.so.1 --library-path /cache/a70-luks-bin/lib:/cache/a70-luks-bin/usrlib /cache/a70-luks-bin/cryptsetup"
mkdir -p /run/cryptsetup

open_mapper() {
  if [ -b "/dev/mapper/$MAPPER" ]; then
    echo "Volume /dev/mapper/$MAPPER is already open."
  elif printf "%s" "$OPEN_KEY" | $CS luksOpen --disable-locks "$DEV" "$MAPPER" - 2>/dev/null; then
    echo "Auto-opened pre-encrypted volume (no passphrase set yet)."
  else
    $CS luksOpen --disable-locks "$DEV" "$MAPPER"
  fi
}

case "${1:-}" in
  open)
    open_mapper
    mkdir -p /data
    mountpoint -q /data 2>/dev/null || mount -t ext4 "/dev/mapper/$MAPPER" /data
    echo "Mounted encrypted /data."
    ;;
  close)
    sync
    umount /data 2>/dev/null || true
    $CS luksClose --disable-locks "$MAPPER"
    echo "Closed encrypted /data."
    ;;
  enable-encryption)
    if ! printf "%s" "$OPEN_KEY" | $CS luksOpen --test-passphrase --disable-locks "$DEV" - 2>/dev/null; then
      echo "Volume already has a custom passphrase. Use: /cache/a70-luks change-key"
      exit 0
    fi
    echo "Enabling Full-Disk Encryption in-place (ZERO data loss)..."
    printf "New passphrase: "
    stty -echo 2>/dev/null || true
    read -r p1
    stty echo 2>/dev/null || true
    echo ""
    printf "Confirm passphrase: "
    stty -echo 2>/dev/null || true
    read -r p2
    stty echo 2>/dev/null || true
    echo ""
    if [ -z "$p1" ] || [ "$p1" != "$p2" ]; then echo "Passphrases do not match."; exit 1; fi
    printf "%s" "$OPEN_KEY" > /tmp/.k_old
    printf "%s" "$p1" > /tmp/.k_new
    chmod 600 /tmp/.k_old /tmp/.k_new
    $CS luksAddKey --disable-locks --pbkdf argon2id --pbkdf-memory 131072 --pbkdf-parallel 4 --iter-time 1000 --key-file /tmp/.k_old "$DEV" /tmp/.k_new
    $CS luksRemoveKey --disable-locks "$DEV" /tmp/.k_old
    rm -f /tmp/.k_old /tmp/.k_new
    sync
    echo "Encryption ENABLED! All data preserved. You can reboot into System now."
    ;;
  disable-encryption)
    echo "Switching back to open default key (ZERO data loss)..."
    printf "Current passphrase: "
    stty -echo 2>/dev/null || true
    read -r p1
    stty echo 2>/dev/null || true
    echo ""
    printf "%s" "$p1" > /tmp/.k_old
    printf "%s" "$OPEN_KEY" > /tmp/.k_new
    chmod 600 /tmp/.k_old /tmp/.k_new
    $CS luksAddKey --disable-locks --pbkdf argon2id --pbkdf-memory 32768 --pbkdf-parallel 4 --iter-time 200 --key-file /tmp/.k_old "$DEV" /tmp/.k_new
    $CS luksRemoveKey --disable-locks "$DEV" /tmp/.k_old
    rm -f /tmp/.k_old /tmp/.k_new
    sync
    echo "Boot passphrase removed (transparent boot restored). You can reboot into System now."
    ;;
  change-key)
    if printf "%s" "$OPEN_KEY" | $CS luksOpen --test-passphrase --disable-locks "$DEV" - 2>/dev/null; then
      echo "Detected pre-encrypted volume (no custom passphrase set yet)."
      exec "$0" enable-encryption
    fi
    echo "Changing LUKS2 passphrase (data is preserved)..."
    $CS luksChangeKey --disable-locks "$DEV"
    echo "Passphrase changed successfully. You can reboot into System now."
    ;;
  factory-reset)
    echo "Safe offline factory reset: erases user/app data, KEEPS Ubuntu Touch OS."
    open_mapper
    mkdir -p /data
    mountpoint -q /data 2>/dev/null || mount -t ext4 "/dev/mapper/$MAPPER" /data
    rm -rf /data/user-data /data/system-data /data/android-data /cache/recovery
    sync
    umount /data
    $CS luksClose --disable-locks "$MAPPER"
    echo "Factory reset complete! You can reboot into System now."
    ;;
  erase)
    echo "WARNING: This permanently destroys ALL LUKS2 keys, tokens, and headers!"
    echo "         (Reinstalling Ubuntu Touch afterward requires a PC or SD backup.)"
    printf "Type ERASE to confirm: "
    read -r ans
    if [ "$ans" != "ERASE" ]; then echo "Aborted."; exit 1; fi
    umount /data 2>/dev/null || true
    $CS luksClose --disable-locks "$MAPPER" 2>/dev/null || true
    $CS luksErase --disable-locks -q "$DEV"
    dd if=/dev/zero of="$DEV" bs=1048576 count=16 2>/dev/null || true
    sync
    echo "All LUKS2 keys, tokens, and headers destroyed."
    ;;
  status)
    $CS luksDump "$DEV"
    ;;
  -h|--help|help)
    cat << 'HELP'
Usage: /cache/a70-luks <command>

Offline TWRP LUKS2 manager for Samsung Galaxy A70 (no PC required):
  open                Unlock LUKS2 userdata and mount /data
  close               Sync, unmount /data, and close LUKS2 mapper
  enable-encryption   Set a boot passphrase in-place (ZERO data loss)
  disable-encryption  Remove boot passphrase / silent boot (ZERO data loss)
  change-key          Change LUKS2 passphrase safely (ZERO data loss)
  factory-reset       Wipe user/app data only (keeps OS & encryption)
  erase               Destroy all LUKS2 keys + header (IRREVERSIBLE!)
  status              Inspect LUKS2 header (cryptsetup luksDump)
HELP
    ;;
  *)
    echo "Usage: /cache/a70-luks {open|close|enable-encryption|disable-encryption|change-key|factory-reset|erase|status|--help}"
    exit 1
    ;;
esac
'@

    $tmpScript = [System.IO.Path]::GetTempFileName()
    try {
        Write-Utf8NoBomLF -Path $tmpScript -Content $offlineScript
        & adb push $tmpScript /cache/a70-luks | Out-Null
    } finally {
        Remove-Item -Force -ErrorAction SilentlyContinue $tmpScript
    }
    & adb shell "chmod 755 /cache/a70-luks /cache/a70-luks-bin/lib/ld-musl-aarch64.so.1 /cache/a70-luks-bin/cryptsetup && sync"
}

function Invoke-Install {
    Require-Tool "adb"
    Require-Tool "docker"

    Write-Host "=== Ubuntu Touch $Release (Halium 11) — Full Install / Reinstall (Windows) ==="
    Wait-ForTwarp
    Backup-Partitions

    Write-Host ""
    Write-Host "=== Optional Full-Disk Encryption (LUKS2 AES-256-XTS + Argon2id) ==="
    Write-Host "  Note: userdata is ALWAYS pre-encrypted with LUKS2 so you can enable"
    Write-Host "  a secret boot passphrase anytime later with ZERO data loss."
    Write-Host "  - Answer 'N' (default): silent boot with NO password required now."
    Write-Host "  - Answer 'Y': enables a random 10-character initial passphrase now"
    Write-Host "    (shown at the end; changeable anytime in TWRP with /cache/a70-luks change-key)."
    Write-Host ""
    $encAns = Read-Host "Enable a boot passphrase now? [y/N]"
    $usePassphrase = ($encAns -match "^[Yy]$")
    $autoGeneratedPass = $false
    $initPass = $DefaultOpenKey
    $pbkdfMem = 32768
    $pbkdfIter = 200

    $kbLayout = "it"
    if ($usePassphrase) {
        $pbkdfMem = 131072
        $pbkdfIter = 1000
        $kbIn = Read-Host "Keyboard layout for unl0kr touch screen [default: it]"
        if (-not [string]::IsNullOrWhiteSpace($kbIn)) {
            $kbLayout = $kbIn
        }
        while ($true) {
            $sec1 = Read-Host -AsSecureString "Enter LUKS2 boot passphrase (leave empty to auto-generate a random 10-char key)"
            $p1 = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec1))
            if ([string]::IsNullOrEmpty($p1)) {
                $initPass = New-RandomPassphrase -Length 10
                $autoGeneratedPass = $true
                Write-Host ">>> Empty passphrase: a random 10-character key will be generated and shown at the end."
                break
            }
            $sec2 = Read-Host -AsSecureString "Confirm LUKS2 boot passphrase"
            $p2 = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec2))
            if ($p1 -ceq $p2) {
                $initPass = $p1
                break
            }
            Write-Host "Passphrases do not match. Try again (or press Enter to auto-generate)."
        }
    }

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

    Write-Host ">>> Building kernel, LUKS2 initrd, vendor overrides, Halium 11 GSI, and rootfs.img inside Docker..."
    Write-Host "    (First run compiles Linux 4.14.190 and may take 20-40 minutes.)"
    & docker run --rm -v "${RepoRoot}:/work" -w /work ubuntu:24.04 bash -euo pipefail -c @"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates cpio curl e2fsprogs fakeroot gcc-aarch64-linux-gnu git gzip libc6-dev-arm64-cross libglib2.0-bin python3 tar xz-utils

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

/work/scripts/patch-initrd-luks.sh /work/build-halium11 '$kbLayout'

if [ ! -f /work/build-halium11/audio.hidl_compat_v3.default.so ]; then
  /work/scripts/build-audio-hidl-compat.sh /work/build-halium11
fi

if [ ! -f /work/build-$Release/rootfs.img ]; then
  /work/scripts/build-rootfs-halium11.sh '$Release'
fi
"@

    $kernelImg = Join-Path $H11Build "kernel-out\arch\arm64\boot\Image.gz-dtb"
    $bootOut = Join-Path $H11Build "halium-boot-h11-luks.img"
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

    Write-Host ">>> Repacking Halium 11 LUKS2 boot image inside Docker..."
    & docker run --rm -v "${RepoRoot}:/work" -w /work python:3-slim python3 /work/scripts/repack-boot.py `
        --orig /work/backups/boot.img `
        --kernel /work/build-halium11/kernel-out/arch/arm64/boot/Image.gz-dtb `
        --ramdisk /work/build-halium11/initrd-24.04-luks.img `
        --ramdisk-addr 0x02000000 `
        --second-addr 0x00f00000 `
        --cmdline-add "loop.max_part=7" `
        --cmdline-add "selinux=0" `
        --cmdline-add "apparmor=1" `
        --cmdline-add "security=apparmor" `
        --out /work/build-halium11/halium-boot-h11-luks.img

    $androidImg = Join-Path $H11Build "android-rootfs.img"

    Write-Host ""
    Write-Host "Ready to flash:"
    Write-Host "  - Boot image:    $bootOut -> $BootDev"
    Write-Host "  - Android GSI:   $androidImg -> /data/android-rootfs.img"
    Write-Host "  - Ubuntu rootfs: $RootfsImg -> /data/rootfs.img"
    if ($usePassphrase) {
        if ($autoGeneratedPass) {
            Write-Host "  - Encryption:    ENABLED (LUKS2 AES-256-XTS + Argon2id, random 10-char initial key)"
        } else {
            Write-Host "  - Encryption:    ENABLED (LUKS2 AES-256-XTS + Argon2id, your custom passphrase)"
        }
        Write-Host "                   (ERASES $UserdataDev)"
    } else {
        Write-Host "  - Encryption:    PRE-ENCRYPTED OPEN (LUKS2 AES-256-XTS, silent boot with no password)"
        Write-Host "                   (ERASES $UserdataDev; lets you enable a passphrase later with ZERO data loss!)"
    }
    Write-Host ""

    $confirm = Read-Host "Type YES to start flashing (experimental, proceed at your own risk)"
    if ($confirm -ne "YES") {
        Write-Host "Aborted."
        exit 1
    }

    $bundleDir = Join-Path $H11Build "unl0kr-bundle"
    $csCmd = "/tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup"

    Write-Host ">>> Preparing LUKS2 volume on $UserdataDev..."
    & adb shell "rm -rf /tmp/cs && mkdir -p /tmp/cs /run/cryptsetup"
    & adb push (Join-Path $bundleDir "lib") /tmp/cs/lib | Out-Null
    & adb push (Join-Path $bundleDir "usr\lib") /tmp/cs/usrlib | Out-Null
    & adb push (Join-Path $bundleDir "sbin\cryptsetup") /tmp/cs/cryptsetup | Out-Null
    & adb shell "chmod 755 /tmp/cs/lib/ld-musl-aarch64.so.1 /tmp/cs/cryptsetup"
    & adb shell "umount /tmp/r 2>/dev/null || true; umount /sdcard 2>/dev/null || true; umount /data 2>/dev/null || true; $csCmd luksClose --disable-locks $LuksMapper 2>/dev/null || true"

    $tmpKey = [System.IO.Path]::GetTempFileName()
    try {
        Write-Utf8NoBomLF -Path $tmpKey -Content $initPass
        & adb push $tmpKey /tmp/k_init | Out-Null
    } finally {
        Remove-Item -Force -ErrorAction SilentlyContinue $tmpKey
    }

    Write-Host ">>> Formatting $UserdataDev with LUKS2 (aes-xts-plain64, 512-bit, sha256, argon2id)..."
    & adb shell "chmod 600 /tmp/k_init && $csCmd luksFormat --disable-locks --type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha256 --pbkdf argon2id --pbkdf-memory $pbkdfMem --pbkdf-parallel 4 --iter-time $pbkdfIter -q $UserdataDev /tmp/k_init && $csCmd luksOpen --disable-locks --key-file /tmp/k_init $UserdataDev $LuksMapper && rm -f /tmp/k_init"

    Write-Host ">>> Formatting /dev/mapper/$LuksMapper as ext4 and mounting at /data..."
    & adb shell "mke2fs -t ext4 -O ^metadata_csum -F /dev/mapper/$LuksMapper && mkdir -p /data && mount -t ext4 /dev/mapper/$LuksMapper /data && mountpoint -q /data"

    Write-Host ">>> Flashing Halium 11 boot image..."
    & adb push $bootOut /tmp/halium-boot.img
    & adb shell "dd if=/tmp/halium-boot.img of=$BootDev bs=4194304 && rm -f /tmp/halium-boot.img && sync"

    Write-Host ">>> Pushing android-rootfs.img to /data/..."
    & adb push $androidImg /data/android-rootfs.img

    Write-Host ">>> Pushing rootfs.img ($Release) to /data/..."
    & adb push $RootfsImg /data/rootfs.img

    & adb shell "sync && ls -lh /data/rootfs.img /data/android-rootfs.img"

    Install-OfflineLuksManager -BundleDir $bundleDir

    Write-Host ">>> Unmounting /data and closing LUKS2 mapper..."
    & adb shell "sync && umount /data && $csCmd luksClose --disable-locks $LuksMapper && rm -rf /tmp/cs && sync"

    if ($usePassphrase) {
        Write-Host ""
        Write-Host "========================================================================"
        Write-Host " INSTALL COMPLETE — LUKS2 FULL-DISK ENCRYPTION ENABLED"
        Write-Host "========================================================================"
        if ($autoGeneratedPass) {
            Write-Host " INITIAL UNLOCK PASSPHRASE (10 chars):  $initPass"
            Write-Host ""
            Write-Host " Write this down for your first boot on the unl0kr keyboard!"
        } else {
            Write-Host " Your custom LUKS2 boot passphrase is active (unl0kr layout: $kbLayout)."
        }
        Write-Host ""
        Write-Host " How to change this passphrase anytime later (ZERO data loss):"
        Write-Host "   1) Boot into TWRP:"
        Write-Host "        - From Ubuntu Touch Terminal:  sudo reboot recovery"
        Write-Host "        - Or power off and hold Vol+ + Power with USB connected"
        Write-Host "   2) In TWRP Terminal (no PC needed), run:"
        Write-Host "        /cache/a70-luks change-key"
        Write-Host "========================================================================"
        Write-Host ""
    } else {
        Write-Host ""
        Write-Host "========================================================================"
        Write-Host " INSTALL COMPLETE — TRANSPARENT PRE-ENCRYPTION (NO PASSWORD AT BOOT)"
        Write-Host "========================================================================"
        Write-Host " Your phone will boot straight into Ubuntu Touch without asking a key."
        Write-Host " Because userdata is pre-encrypted with LUKS2, you can enable a secret"
        Write-Host " boot passphrase ANYTIME LATER with ZERO data loss:"
        Write-Host ""
        Write-Host "   - From TWRP Terminal (no PC):  /cache/a70-luks enable-encryption"
        Write-Host "========================================================================"
        Write-Host ""
    }
    Write-Host ">>> Rebooting into Ubuntu Touch $Release..."
    & adb reboot
}

function Invoke-Wipe {
    Require-Tool "adb"

    Write-Host "=== Ubuntu Touch $Release — Safe Factory Reset (via TWRP) ==="
    Write-Host "Deletes ONLY /data/user-data, /data/system-data, /data/android-data"
    Write-Host "and KEEPS /data/rootfs.img and /data/android-rootfs.img intact."
    Write-Host ""
    Wait-ForTwarp

    $magic = (& adb shell "head -c 4 $UserdataDev 2>/dev/null" | Out-String).Trim()
    if ($magic -eq "LUKS") {
        Write-Host ">>> Detected LUKS2-encrypted userdata."
        & adb shell "mount /cache 2>/dev/null || true; [ -x /cache/a70-luks ]"
        if ($LASTEXITCODE -ne 0) {
            throw "/cache/a70-luks is not installed on the phone. Run option [1] (Full Install) or install /cache/a70-luks first."
        }
        $confirm = Read-Host "Type YES to erase all Ubuntu Touch user data (keeps OS & encryption) and reboot"
        if ($confirm -ne "YES") {
            Write-Host "Aborted."
            exit 1
        }
        & adb shell -t "/cache/a70-luks factory-reset"
        if ($LASTEXITCODE -ne 0) {
            throw "LUKS2 factory-reset failed."
        }
        Write-Host ">>> Rebooting into Ubuntu Touch welcome wizard..."
        & adb reboot
        return
    }

    & adb shell "mount /data 2>/dev/null || true"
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
