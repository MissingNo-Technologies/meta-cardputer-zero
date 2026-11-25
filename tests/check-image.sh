#!/usr/bin/env bash
# Check a built image: boot partition (config.txt, cmdline.txt, kernel, DTB,
# overlays) against the vendor image baseline, and the root filesystem (board
# packages and files). Reads the image files directly (mtools, debugfs): no
# mount, no root. TAP output.
#
#   tests/check-image.sh [IMAGE_BASENAME]      (default: cardputer-zero-minimal-image)
#
# Env: DEPLOY (default build/build/tmp/deploy/images/cardputer-zero),
#      REGDOM (expected Wi-Fi regulatory domain on the cmdline; default: none),
#      PROFILE=release|bench (default release; bench: the hwtest bench image, root
#      logs in without a password).
#
# The root filesystem is read from the WIC's second partition (what gets flashed),
# and the manifest must come from the same build (same image name).
# shellcheck disable=SC2317  # helpers are called through t()
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEPLOY="${DEPLOY:-$ROOT/build/build/tmp/deploy/images/cardputer-zero}"
NAME="${1:-cardputer-zero-minimal-image}"
REGDOM="${REGDOM:-}"
PROFILE="${PROFILE:-release}"
case "$PROFILE" in release|bench) ;; *) echo "Bail out! PROFILE must be release or bench"; exit 1;; esac
wic="$DEPLOY/$NAME-cardputer-zero.rootfs.wic.bz2"
manifest="$DEPLOY/$NAME-cardputer-zero.rootfs.manifest"
for f in "$wic" "$manifest"; do [[ -e "$f" ]] || { echo "Bail out! missing: $f"; exit 1; }; done
# The deploy links point to timestamped files of one build: refuse a mix.
wname="$(basename "$(readlink -f "$wic")" .wic.bz2)"
mname="$(basename "$(readlink -f "$manifest")" .manifest)"
[[ "$wname" == "$mname" ]] || { echo "Bail out! image and manifest from different builds: $wname, $mname"; exit 1; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
bzcat "$wic" > "$tmp/img.wic"
start=$(sfdisk -d "$tmp/img.wic" | awk -F'start=' '/img.wic1/{split($2,a,",");print a[1]+0}')
read -r rstart rsize < <(sfdisk -d "$tmp/img.wic" | awk -F'[=,]' '/img.wic2/{print $2+0, $4+0}')
[[ -n "${rstart:-}" && -n "${rsize:-}" ]] || { echo "Bail out! no root partition in the WIC"; exit 1; }
ext4="$tmp/root.ext4"
dd if="$tmp/img.wic" of="$ext4" bs=512 skip="$rstart" count="$rsize" status=none
export MTOOLS_SKIP_CHECK=1
fat="$tmp/img.wic@@$((start * 512))"
mtype -i "$fat" ::/config.txt > "$tmp/config.txt" || { echo "Bail out! no config.txt"; exit 1; }
mtype -i "$fat" ::/cmdline.txt > "$tmp/cmdline.txt" || { echo "Bail out! no cmdline.txt"; exit 1; }
cfg="$tmp/config.txt"; cmd="$tmp/cmdline.txt"

n=0; fail=0
t() { local d="$1"; shift; n=$((n + 1)); if "$@"; then echo "ok $n - $d"; else echo "not ok $n - $d"; fail=1; fi; }
# Effective value of a key: the last uncommented assignment wins (no [filter] sections used).
eff() { grep -E "^$1=" "$cfg" | tail -1 | cut -d= -f2-; }
has() { grep -qxF "$1" "$cfg"; }
hasnt() { ! grep -qxF "$1" "$cfg"; }
fatfile() { mdir -i "$fat" -b "::/$1" >/dev/null 2>&1; }
rootfs() { debugfs -R "$1" "$ext4" 2>/dev/null; }
rfile() { rootfs "stat $1" | grep -q '^Inode:'; }
pkg() { grep -q "^$1 " "$manifest"; }

# --- boot partition: config.txt ---
t "config.txt: no [filter] sections (eff() assumes none)" bash -c "! grep -qE '^\[' '$cfg'"
t "config.txt: arm_64bit=1"                       [ "$(eff arm_64bit)" = 1 ]
t "config.txt: dtparam=audio effective value is off" \
  [ "$(grep -E '^dtparam=audio=' "$cfg" | tail -1)" = "dtparam=audio=off" ]
t "config.txt: gpu_mem=128"                       [ "$(eff gpu_mem)" = 128 ]
t "config.txt: enable_uart=1 (expansion-port UART)" [ "$(eff enable_uart)" = 1 ]
for l in "dtparam=i2s=on" "dtparam=spi=on" "dtparam=i2c_arm=on" "camera_auto_detect=0" \
         "display_auto_detect=1" "max_framebuffers=2" "disable_fw_kms_setup=1" "arm_boost=1" \
         "disable_overscan=1" "dtoverlay=vc4-kms-v3d,cma-64" "dtoverlay=dwc2" \
         "dtoverlay=cardputerzero-v5-overlay" "dtoverlay=bq27220_v5" \
         "dtoverlay=gpio-ir,gpio_pin=13,gpio_pull=up" "dtoverlay=gpio-ir-tx,gpio_pin=12"; do
  t "config.txt: $l" has "$l"
done
# One image for both editions: the camera and IMU overlays are applied at boot on
# the Full only (cardputer-zero-edition), so config.txt must not load them.
for l in "dtoverlay=imx219" "dtoverlay=bmi270_bmm150_overlay"; do
  t "config.txt: no $l (applied at runtime on the Full)" hasnt "$l"
  t "overlay on the card for runtime use: overlays/${l#dtoverlay=}.dtbo" fatfile "overlays/${l#dtoverlay=}.dtbo"
done
t "installed: cardputer-zero-edition" bash -c "grep -q '^cardputer-zero-edition ' '$manifest'"
while read -r o; do
  t "overlay on the card: overlays/$o.dtbo" fatfile "overlays/$o.dtbo"
done < <(grep -E '^dtoverlay=' "$cfg" | cut -d= -f2 | cut -d, -f1)

# --- boot partition: cmdline.txt, kernel, DTB ---
t "cmdline.txt: one line"                         [ "$(wc -l < "$cmd")" -le 1 ]
t "cmdline.txt: no unexpanded variable (DP-001)"  bash -c "! grep -q '\\$' '$cmd'"
t "cmdline.txt: no serial console"                bash -c "! grep -qE 'console=(serial|ttyS|ttyAMA)' '$cmd'"
t "cmdline.txt: console=tty1"                     grep -qw 'console=tty1' "$cmd"
t "cmdline.txt: root=/dev/mmcblk0p2"              grep -q 'root=/dev/mmcblk0p2' "$cmd"
if [[ -n "$REGDOM" ]]; then
  t "cmdline.txt: regulatory domain $REGDOM"      grep -qw "cfg80211.ieee80211_regdom=$REGDOM" "$cmd"
else
  t "cmdline.txt: no regulatory domain"           bash -c "! grep -q ieee80211_regdom '$cmd'"
fi
t "kernel8.img present"                           fatfile kernel8.img
t "bcm2710-rpi-cm0.dtb present"                   fatfile bcm2710-rpi-cm0.dtb

# --- root filesystem ---
for p in cardputer-zero-drivers cardputer-zero-firmware cardputer-zero-udev-rules \
         kernel-module-panel-mipi-dbi-m kernel-module-tca8418-keypad-m5stack kernel-module-m5ioe1 \
         kernel-module-es8389-m5stack kernel-module-bq27xxx-battery-i2c \
         kernel-module-spi-bcm2835 kernel-module-snd-soc-bcm2835-i2s \
         kernel-module-gpio-ir-recv kernel-module-gpio-ir-tx kernel-module-cdc-ether \
         kernel-module-spidev; do
  t "installed: $p" bash -c "grep -qE '^$p(-[0-9][^ ]*)? ' '$manifest'"
done
t "installed: cardputer-zero-keymap" bash -c "grep -q '^cardputer-zero-keymap ' '$manifest'"
t "rootfs: keymap loaded at boot (udev rule, vconsole drop-in)" \
  bash -c "debugfs -R 'cat /usr/lib/udev/rules.d/90-cardputer-zero-keymap.rules' '$ext4' 2>/dev/null | grep -q loadkeys && debugfs -R 'cat /usr/lib/systemd/system/systemd-vconsole-setup.service.d/cardputer-zero-keymap.conf' '$ext4' 2>/dev/null | grep -q ExecStartPost"
t "not installed by default: cardputer-zero-splash" bash -c "! grep -q '^cardputer-zero-splash ' '$manifest'"
t "rootfs: LCD init sequence firmware"            rfile "/usr/lib/firmware/cardputerzero,st7789v_lcd.bin"
t "rootfs: BMI270 firmware"                       rfile /usr/lib/firmware/bmi270-init-data.fw
t "rootfs: LCD autoload alias (DP-003)" \
  bash -c "debugfs -R 'cat /usr/lib/modprobe.d/panel-mipi-dbi-m.conf' '$ext4' 2>/dev/null | grep -qx 'alias spi:st7789v_lcd panel_mipi_dbi_m'"
t "rootfs: i2c-dev autoloaded" \
  bash -c "debugfs -R 'cat /usr/lib/modules-load.d/i2c-dev.conf' '$ext4' 2>/dev/null | grep -qx 'i2c-dev'"
kver=$(rootfs "ls /usr/lib/modules" | tr -s ' \t' '\n' | grep -E '^[0-9]+\.[0-9]+' | head -1)
t "rootfs: kernel module directory found ($kver)"  [ -n "$kver" ]
t "rootfs: vendor LCD module under extra/"         rfile "/usr/lib/modules/$kver/extra/panel-mipi-dbi-m.ko.xz"
t "rootfs: RTC driver built in (hctosys at boot)" \
  bash -c "debugfs -R 'cat /usr/lib/modules/$kver/modules.builtin' '$ext4' 2>/dev/null | grep -q 'rtc/rtc-ds1307.ko$'"
t "rootfs: depmod ran (vendor alias in modules.alias)" \
  bash -c "debugfs -R 'cat /usr/lib/modules/$kver/modules.alias' '$ext4' 2>/dev/null | grep -q 'panel_mipi_dbi_m$'"
t "rootfs: no serial getty enabled" \
  bash -c "! debugfs -R 'ls /etc/systemd/system/getty.target.wants' '$ext4' 2>/dev/null | grep -q serial-getty"
if [[ "$PROFILE" == release ]]; then
  t "rootfs: root account locked (no default password)" \
    bash -c "debugfs -R 'cat /etc/shadow' '$ext4' 2>/dev/null | grep -qE '^root:[*!]'"
else
  t "rootfs: bench image, root logs in without a password" \
    bash -c "debugfs -R 'cat /etc/shadow' '$ext4' 2>/dev/null | grep -qE '^root::'"
fi
echo "1..$n"
exit $fail
