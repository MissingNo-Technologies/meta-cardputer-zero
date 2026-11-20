#!/usr/bin/env bash
# Boot the minimal image on an emulated Cardputer Zero and check the board
# support. Needs a QEMU with the cardputer-zero machine and its firmware
# emulation (config.txt overlays -> DTB, cmdline.txt), run in their container;
# both come from a separate project and are not part of this layer.
#
#   scripts/kas build kas/cardputer-zero.yml:tests/kas/vm.yml   (test access)
#   tests/vm-test.sh [WIC]        TAP on stdout; artifacts in build/vm/
#
# Env: CARDPUTER_QEMU_DIR (tree with output/qemu/build/qemu-system-aarch64 and
#      tools/vm/firmware-boot.sh), CARDPUTER_QEMU_IMAGE (container image),
#      VM_SSH_PORT (default 2226), VM_KEEP=1 leaves the VM running.
#
# Emulated: LCD, keyboard, fuel gauge, RTC, I/O expander, codec control path.
# NOT emulated: Wi-Fi/BT (a USB NIC is attached instead), audio data, camera,
# IMU. A pass here is not hardware evidence.
# shellcheck disable=SC2016  # single-quoted commands run on the device
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
QDIR="${CARDPUTER_QEMU_DIR:?set CARDPUTER_QEMU_DIR to the emulator tree}"
IMAGE_TAG="${CARDPUTER_QEMU_IMAGE:?set CARDPUTER_QEMU_IMAGE to the emulator container image}"
QEMU="$QDIR/output/qemu/build/qemu-system-aarch64"
FWBOOT="$QDIR/tools/vm/firmware-boot.sh"
CTR=cardputer-zero-vm
PORT="${VM_SSH_PORT:-2226}"
RUN="$ROOT/build/vm"
WIC="${1:-$ROOT/build/build/tmp/deploy/images/cardputer-zero/cardputer-zero-minimal-image-cardputer-zero.rootfs.wic.bz2}"
die() { echo "vm-test: $*" >&2; exit 2; }
[[ -x "$QEMU" && -x "$FWBOOT" ]] || die "emulator not found in $QDIR"
[[ -f "$WIC" ]] || die "no image: $WIC"

docker rm -f "$CTR" >/dev/null 2>&1 || true
rm -rf "$RUN"; mkdir -p "$RUN"

# Virtual SD card (size a power of two, like real SD cards in QEMU).
bzip2 -dc "$WIC" > "$RUN/sd.img"
size=$(stat -c %s "$RUN/sd.img"); p=1; while (( p < size )); do p=$((p * 2)); done
truncate -s "$p" "$RUN/sd.img"
start=$(python3 -I -c 'import struct,sys; d=open(sys.argv[1],"rb").read(512); print(struct.unpack_from("<I",d,446+8)[0])' "$RUN/sd.img")
echo "$((start * 512))" > "$RUN/boot.offset"

# DHCP on the emulated USB NIC through systemd-network-generator (ip=dhcp);
# the image itself configures no network.
export VM_EXTRA_CMDLINE="ip=dhcp ${VM_EXTRA_CMDLINE:-}"
docker run -d --rm --name "$CTR" --network host -u "$(id -u):$(id -g)" -e HOME=/tmp -e VM_EXTRA_CMDLINE \
  -v "$RUN:$RUN" -v "$QDIR:$QDIR:ro" -w "$RUN" "$IMAGE_TAG" \
  "$FWBOOT" "$RUN" "$QEMU" "$PORT" -display none >/dev/null

# Test image: root has an empty password (tests/kas/vm.yml); askpass answers "".
printf '#!/bin/sh\necho\n' > "$RUN/askpass"; chmod +x "$RUN/askpass"
# shellcheck disable=SC2054  # commas belong to ssh option values
SSH=(env SSH_ASKPASS="$RUN/askpass" SSH_ASKPASS_REQUIRE=force
     ssh -p "$PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5
     -o PreferredAuthentications=password,keyboard-interactive -o PubkeyAuthentication=no
     -o LogLevel=ERROR root@127.0.0.1)
vssh() { "${SSH[@]}" "$@" </dev/null; }
mon() { printf "%s\n" "$1" | socat - "UNIX-CONNECT:$RUN/monitor.sock" >/dev/null; }

n=0; fail=0
tap() { n=$((n+1)); if [[ "$1" == ok ]]; then echo "ok $n - $2${3:+ # $3}"; else echo "not ok $n - $2${3:+ # $3}"; fail=$((fail+1)); fi; }
# chk DESC SCRIPT: SCRIPT runs under sh on the device, sent on stdin.
chk() { local d="$1" o; if o=$("${SSH[@]}" sh -s <<<"$2" 2>&1); then tap ok "$d" "$(head -c 160 <<<"$o" | tr '\n' ' ')"; else tap "not ok" "$d" "$(head -c 300 <<<"$o" | tr '\n' ' ')"; fi; }

t0=$(date +%s); up=no
for _ in $(seq 90); do
  if vssh true 2>/dev/null; then up=yes; break; fi
  docker ps -q --filter "name=^${CTR}$" | grep -q . || break
  sleep 10
done
if [[ "$up" == yes ]]; then tap ok "boots; SSH" "$(( $(date +%s) - t0 )) s"
else tap "not ok" "boots; SSH"; tail -40 "$RUN/serial.log" | sed 's/^/# /'; echo "1..$n"; exit 1; fi

vssh 'timeout 300 systemctl is-system-running --wait' >/dev/null 2>&1 || true
chk "no failed systemd units" 'f=$(systemctl --failed --no-legend --plain | awk "{print \$1}"); [ -z "$f" ] || { echo "$f"; exit 1; }'
chk "no login getty on ttyS0 (expansion-port UART)" '! systemctl is-active -q serial-getty@ttyS0.service'
chk "vendor board drivers loaded" 'm=$(lsmod | awk "{print \$1}"); for x in m5ioe1 tca8418_keypad_m5stack panel_mipi_dbi_m pwm_bl_m5stack bq27xxx_battery_i2c es8389_m5stack cardputerzero_audio; do echo "$m" | grep -qx "$x" || { echo "missing $x"; exit 1; }; done; echo all'
chk "LCD autoloaded through the modprobe alias (DP-003)" 'modprobe -R spi:st7789v_lcd | grep -qx panel_mipi_dbi_m'
chk "LCD: DRM panel and /dev/fb_lcd" 'ls -l /dev/fb_lcd && cat /sys/class/graphics/fb0/virtual_size'
chk "console on the LCD (fbcon bound)" 'grep -l "frame buffer" /sys/class/vtconsole/vtcon*/name | while read -r f; do cat "${f%name}bind"; done | grep -qx 1'
chk "keyboard: TCA8418 input device" 'grep -A5 -i tca8418 /proc/bus/input/devices | grep -q "Handlers=.*event"'
chk "battery: fuel gauge in power_supply" 'ls /sys/class/power_supply/ | grep -i bq27 && cat /sys/class/power_supply/bq27*/capacity'
chk "RTC: rx8130 (rtc-ds1307) is rtc0, readable" 'cat /sys/class/rtc/rtc0/name /sys/class/rtc/rtc0/date && grep -q "^rtc-ds1307" /sys/class/rtc/rtc0/name'
chk "RTC: system clock set from it at boot (hctosys)" 'dmesg | grep -i "setting system clock to"'
chk "i2c-dev loaded (/dev/i2c-*)" 'ls /dev/i2c-*'
chk "sound card registered" 'cat /proc/asound/cards | grep -v "^--" | grep -q .'
mon "screendump $RUN/lcd.ppm lcd" || true
if [[ -f "$RUN/lcd.ppm" ]]; then tap ok "LCD screenshot" "build/vm/lcd.ppm"; else tap "not ok" "LCD screenshot"; fi

[[ "${VM_KEEP:-0}" == 1 ]] || docker rm -f "$CTR" >/dev/null 2>&1 || true
echo "1..$n"
exit $(( fail > 0 ))
