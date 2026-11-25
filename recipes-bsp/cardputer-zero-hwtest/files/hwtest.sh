#!/bin/sh
# SPDX-License-Identifier: MIT
# Cardputer Zero hardware test (meta-cardputer-zero). Runs on the board.
#
#   hwtest            automatic checks, then guided checks (answer y/n/s)
#   hwtest --auto     automatic checks only (also run at boot by
#                     cardputer-zero-hwtest.service when the kernel command
#                     line has cardputer.hwtest=auto)
#   hwtest failed     only the checks that failed in the latest report
#   hwtest w c03 h13  only the checks whose IDs start with these (any case);
#                     combines with failed and --auto
#
# Exit status: 0 no check failed, 1 at least one check failed, 2 setup error
# (no place to write the report).
#
# Writes a report and logs to the boot partition (FAT), hwtest/<run>/, so they
# can be read on a PC: tests/hw-collect.sh in the layer copies them into the
# repository. Configures no network: the Ethernet check only asks for a DHCP
# lease. Serial numbers and MAC addresses are redacted; Wi-Fi and Bluetooth
# scans record counts only, never names.
#
# Typed only with letters and digits, in case the console keymap for the
# Sym-layer symbols is not loaded (K02 checks it, and loads it if needed).
# shellcheck disable=SC2015,SC2010,SC2012,SC2016
#   SC2015: a && b || c for one-line results (res always succeeds)
#   SC2010/SC2012: ls on sysfs/devfs names, which are plain
#   SC2016: single-quoted scripts for sh -c, expanded there
set -u
HWTEST_VERSION=10
AUTO=0; FAILED=0; SEL=""
for arg in "$@"; do
    case "$arg" in
        --auto) AUTO=1;;
        failed) FAILED=1;;
        *) SEL="$SEL $(printf '%s' "$arg" | tr '[:lower:]' '[:upper:]')";;
    esac
done

# ---------------------------------------------------------------- output
BOOTDEV=/dev/mmcblk0p1
MNT=$(awk -v d="$BOOTDEV" '$1 == d { print $2; exit }' /proc/mounts)
if [ -z "$MNT" ]; then
    MNT=/run/hwtest-boot
    mkdir -p "$MNT"
    mount -t vfat "$BOOTDEV" "$MNT" 2>/dev/null || MNT=""
fi
if [ -n "$MNT" ] && [ -w "$MNT" ]; then BASE="$MNT/hwtest"; else BASE=/home/root/hwtest; fi
mkdir -p "$BASE" || { echo "hwtest: cannot create $BASE" >&2; exit 2; }
CFG="$MNT/config.txt"; [ -n "$MNT" ] && [ -f "$CFG" ] || CFG=""
# Edition as detected at boot by cardputer-zero-edition (the Full has the IMU).
EDITION=$(cat /run/cardputer-zero/edition 2>/dev/null || echo unknown)
# "failed": the FAIL rows of the latest report on the card
PREV=$(ls -1 "$BASE" 2>/dev/null | grep '^run' | tail -n 1)
if [ "$FAILED" = 1 ]; then
    ids=$( [ -n "$PREV" ] && sed -n 's/^| \([A-Z0-9]*\) | FAIL |.*/\1/p' "$BASE/$PREV/report.md" 2>/dev/null | tr '\n' ' ')
    if [ -z "$ids" ]; then echo "No failed checks in ${PREV:-any report}: nothing to rerun"; exit 0; fi
    echo "Rerunning the failed checks of $PREV: $ids"
    SEL="$SEL $ids"
fi
nrun=$(ls -1 "$BASE" 2>/dev/null | wc -l)
RUN=$(printf 'run%02d-%s' "$((nrun + 1))" "$EDITION")
OUT="$BASE/$RUN"; LOG="$OUT/logs"
mkdir -p "$LOG" || { echo "hwtest: cannot create $LOG" >&2; exit 2; }
R="$OUT/report.md"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Redact identifiers: MAC/BD addresses, the SoC serial and firmware-provided
# MAC addresses on the command line.
redact() {
    sed -E -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g' \
           -e 's/(serial=)0x[0-9A-Fa-f]+/\1REDACTED/g' \
           -e 's/(macaddr=)[^ ]+/\1REDACTED/g' \
           -e 's/(Serial[^:]*: *)[0-9A-Fa-f]{8,}/\1REDACTED/g'
}
save() { f="$1"; shift; { "$@"; } 2>&1 | redact > "$LOG/$f"; }

# Run a command with a time limit (busybox here has no timeout(1)): SIGTERM at
# the limit, SIGKILL 2 s later if it is still running.
to() {
    s=$1; shift
    "$@" & p=$!
    ( sleep "$s"; kill "$p" 2>/dev/null && sleep 2 && kill -9 "$p" 2>/dev/null ) & w=$!
    wait "$p"; rc=$?
    kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
    return $rc
}

npass=0; nfail=0; nskip=0; ninfo=0
# on ID...: true if one of the IDs is selected (no selection: all are)
on() {
    [ -z "$SEL" ] && return 0
    for id in "$@"; do for x in $SEL; do case "$id" in "$x"*) return 0;; esac; done; done
    return 1
}
# res ID STATUS TITLE DETAIL   (STATUS: PASS FAIL SKIP INFO); unselected IDs are not recorded
res() {
    on "$1" || return 0
    d=$(printf '%s' "$4" | tr '\n|' ' /' | cut -c1-240)
    printf '| %s | %s | %s | %s |\n' "$1" "$2" "$3" "$d" >> "$R"
    case "$2" in PASS) npass=$((npass + 1));; FAIL) nfail=$((nfail + 1));;
                 SKIP) nskip=$((nskip + 1));; *) ninfo=$((ninfo + 1));; esac
    printf '%-4s %s %s\n' "$2" "$1" "$3"
}
# chk ID TITLE DETAIL CMD...   PASS if CMD succeeds
chk() { i=$1; t=$2; dt=$3; shift 3; if "$@" >/dev/null 2>&1; then res "$i" PASS "$t" "$dt"; else res "$i" FAIL "$t" "$dt"; fi; }

# ask PROMPT -> sets $a to y, n or s (auto mode: s)
ask() {
    a=s
    [ "$AUTO" = 1 ] && return 0
    while :; do
        printf '%s [y/n/s] ' "$1"
        read -r a || a=s
        case "$a" in y|n|s) return 0;; esac
    done
}
note() {
    nt=""
    [ "$AUTO" = 1 ] && return 0
    printf 'Note (Enter=none): '
    read -r nt || nt=""
}
# manual ID TITLE PROMPT [extra detail]: record a y/n/s answer
manual() {
    ask "$3"
    case "$a" in
        y) res "$1" PASS "$2" "${4:-}";;
        n) note; res "$1" FAIL "$2" "${4:-} ${nt}";;
        *) res "$1" SKIP "$2" "$([ "$AUTO" = 1 ] && echo 'auto mode' || echo 'skipped')";;
    esac
}
pause() { [ "$AUTO" = 1 ] && return 0; printf '%s, then Enter ' "$1"; read -r _ || :; }

sysrd() { cat "$1" 2>/dev/null; }
# integer from a sysfs file, 0 if absent or empty
num() { v=$(cat "$1" 2>/dev/null); case "$v" in ''|*[!0-9-]*) echo 0;; *) echo "$v";; esac; }
# kernel log lines by level (busybox dmesg has no -l): klog 0-3 = errors, klog 4 = warnings
klog() { dmesg -r | grep -E "^<[$1]>"; }
hasmod() { lsmod | awk '{print $1}' | grep -qx "$1"; }
i2cbound() { [ -e "/sys/bus/i2c/devices/$1/driver" ]; }
# USB devices (not interfaces) by sysfs path, e.g. 1-1.2
usbsnap() { ls /sys/bus/usb/devices 2>/dev/null | grep -E '^[0-9]+-[0-9.]+$' | sort; }
usbdesc() { u=/sys/bus/usb/devices/$1; echo "$1 $(sysrd "$u/idVendor"):$(sysrd "$u/idProduct") $(sysrd "$u/speed")M $(sysrd "$u/product")"; }
usbfind() { for u in /sys/bus/usb/devices/*; do [ "$(sysrd "$u/idVendor"):$(sysrd "$u/idProduct")" = "$1" ] && { echo "${u##*/}"; return 0; }; done; return 1; }
# usbwait SECONDS: first USB device not in $TMP/usb0 (taken by the caller), in $nu
usbwait() {
    nu=""; i=0
    while [ $i -lt "$1" ]; do
        nu=$(usbsnap | grep -vxF -f "$TMP/usb0" | head -n 1); [ -n "$nu" ] && return 0
        sleep 1; i=$((i + 1))
    done
    return 1
}
upt() { cut -d' ' -f1 /proc/uptime; }
# One NEC frame (address 0x00, command 0x12) as lirc pulse/space durations in
# us: unsigned 32-bit little endian, odd count (ends with a pulse).
u32() { printf '%b' "\\0$(printf %03o $(($1 & 255)))\\0$(printf %03o $((($1 >> 8) & 255)))\\0000\\0000"; }
irframe() {
    u32 9000; u32 4500
    for byte in 0 255 18 237; do
        b=0; while [ $b -lt 8 ]; do
            u32 562; if [ $(((byte >> b) & 1)) = 1 ]; then u32 1687; else u32 562; fi
            b=$((b + 1))
        done
    done
    u32 562
}
# First N bytes of a file, on one line (busybox head has no -c: FEATURE_FANCY_HEAD is off).
clip() { dd if="$2" bs="$1" count=1 2>/dev/null | tr '\n' ' '; }

serial=$(tr -d '\0' 2>/dev/null < /proc/device-tree/serial-number)
board=$( [ -n "$serial" ] && printf '%s' "$serial" | sha256sum | cut -c1-8 || echo unknown)

cat > "$R" <<EOF
# Cardputer Zero hardware test: $RUN

| Field | Value |
|---|---|
| Edition (detected at boot) | $EDITION |
| Board id (hash of the SoC serial) | $board |
| Model | $(tr -d '\0' 2>/dev/null < /proc/device-tree/model) |
| Kernel | $(uname -r) |
| System time at start (UTC, from the RTC) | $(date -u '+%Y-%m-%d %H:%M:%S') |
| Uptime at start (s) | $(cut -d' ' -f1 /proc/uptime) |
| Mode | $([ "$AUTO" = 1 ] && echo auto || echo interactive) |
| Checks | $([ -z "$SEL" ] && echo all || echo "selected:$SEL$([ "$FAILED" = 1 ] && echo " (failed in $PREV)")") |
| hwtest version | $HWTEST_VERSION |
| Layer revision | $(grep -E '^(repo|meta-cardputer-zero|meta|meta-raspberrypi) *=' /etc/buildinfo 2>/dev/null | sed 's/^repo /meta-cardputer-zero /' | tr '\n' ' ' | sed 's/  */ /g') |

| ID | Result | Check | Details |
|---|---|---|---|
EOF

echo "hwtest $RUN -> $OUT"

# ================================================================ automatic
# Let the boot finish first (at boot, the service runs while it completes).
to 180 systemctl is-system-running --wait >/dev/null 2>&1
mkdir -p /sys/kernel/debug 2>/dev/null
grep -q ' /sys/kernel/debug ' /proc/mounts || mount -t debugfs none /sys/kernel/debug 2>/dev/null

st=$(systemctl is-system-running 2>/dev/null)
failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
[ -z "$failed" ] && res S01 PASS "systemd: no failed units" "state=$st" \
                 || res S01 FAIL "systemd: no failed units" "state=$st failed: $failed"
res S02 INFO "boot time" "$(journalctl -b -o cat 2>/dev/null | grep -m1 'Startup finished' )"
# The firmware's undervoltage flag reaches the log only through raspberrypi-hwmon
# ("rpi_volt"): without it, no message would mean nothing.
uv=$(dmesg | grep -ciE 'under-?voltage')
if ! grep -qx rpi_volt /sys/class/hwmon/hwmon*/name 2>/dev/null; then
    res S03 SKIP "no undervoltage reported" "raspberrypi-hwmon not loaded: undervoltage is not reported"
elif [ "$uv" = 0 ]; then res S03 PASS "no undervoltage reported" ""
else res S03 FAIL "no undervoltage reported" "$uv undervoltage messages: check the supply/cable"; fi
res S04 INFO "kernel errors and warnings" "$(klog 0-3 | wc -l) err, $(klog 4 | wc -l) warn (logs/dmesg-err.txt)"
dfr=$(sysrd /sys/kernel/debug/devices_deferred)
[ -z "$dfr" ] && res S05 PASS "no deferred device probes" "" \
              || res S05 FAIL "no deferred device probes" "$dfr"
res S06 INFO "SoC temperature, memory" "$(( $(num /sys/class/thermal/thermal_zone0/temp) / 1000 )) C; $(grep -E '^(MemTotal|CmaTotal)' /proc/meminfo | tr -s ' ' | tr '\n' ' ')"

# vendor modules
miss=""
for m in m5ioe1 tca8418_keypad_m5stack panel_mipi_dbi_m pwm_bl_m5stack bq27xxx_battery_i2c \
         es8389_m5stack cardputerzero_audio powerfail_suo gpio_forwarder; do
    hasmod "$m" || miss="$miss $m"
done
[ -z "$miss" ] && res D01 PASS "vendor board drivers loaded" "" \
               || res D01 FAIL "vendor board drivers loaded" "missing:$miss"
chk D02 "LCD modalias resolves to panel_mipi_dbi_m (DP-003)" "" sh -c 'modprobe -R spi:st7789v_lcd | grep -qx panel_mipi_dbi_m'

# I2C devices on i2c-1 bound to a driver (no bus scan unless one is missing)
exp="1-0010:codec 1-0032:rtc 1-0034:keyboard 1-004f:io-expander 1-0055:fuel-gauge"
[ "$EDITION" = full ] && exp="$exp 1-0068:imu"
miss=""
for e in $exp; do i2cbound "${e%%:*}" || miss="$miss $e"; done
if [ -z "$miss" ]; then res I01 PASS "I2C devices bound (i2c-1)" "$exp"
else res I01 FAIL "I2C devices bound (i2c-1)" "unbound:$miss (scan in logs/i2cdetect-1.txt)"
     save i2cdetect-1.txt i2cdetect -y -r 1
fi

# LCD
fbname=$(sysrd /sys/class/graphics/fb0/name)
vs=$(sysrd /sys/class/graphics/fb0/virtual_size)
[ -e /dev/fb_lcd ] && [ "$vs" = "320,170" ] && res L01 PASS "LCD framebuffer 320x170 (/dev/fb_lcd)" "$fbname $vs" \
                                           || res L01 FAIL "LCD framebuffer 320x170 (/dev/fb_lcd)" "fb0=$fbname size=$vs fb_lcd=$(ls /dev/fb_lcd 2>&1)"
fbc=0
for f in /sys/class/vtconsole/vtcon*; do
    grep -q 'frame buffer' "$f/name" 2>/dev/null && [ "$(cat "$f/bind")" = 1 ] && fbc=1
done
[ "$fbc" = 1 ] && res L02 PASS "console on the LCD (fbcon bound)" "" || res L02 FAIL "console on the LCD (fbcon bound)" ""
bl=$(ls -d /sys/class/backlight/* 2>/dev/null | head -n 1)
[ -n "$bl" ] && res L03 PASS "backlight device" "$(basename "$bl") $(cat "$bl/brightness")/$(cat "$bl/max_brightness")" \
             || res L03 FAIL "backlight device" "none in /sys/class/backlight"

# keyboard
kbd=$(grep -A5 -i 'tca8418' /proc/bus/input/devices | sed -n 's/.*Handlers=.*\(event[0-9]*\).*/\1/p' | head -n 1)
[ -n "$kbd" ] && res K01 PASS "keyboard input device" "$kbd" || res K01 FAIL "keyboard input device" "no TCA8418 in /proc/bus/input/devices"
# The keymap (cardputer-zero-keymap) is loaded at boot by udev: Sym+R (KEY_KP7) gives "-".
# If it is not, load it anyway, so the guided checks can type symbols.
km=/usr/share/keymaps/tca8418_keypad_m5stack_keymap.map
k71=$(dumpkeys 2>/dev/null | grep -m1 -E '^keycode +71 =' | tr -s ' ')
case "$k71" in
    *"= minus"*) res K02 PASS "console keymap loaded at boot (Sym layer)" "$k71";;
    *) if [ -f "$km" ] && loadkeys "$km" > "$TMP/lk" 2>&1; then
           res K02 FAIL "console keymap loaded at boot (Sym layer)" "not loaded ($k71); loaded now by hwtest"
       else res K02 FAIL "console keymap loaded at boot (Sym layer)" "not loaded ($k71); $km: $(clip 160 "$TMP/lk")"; fi;;
esac

# battery
ps=$(ls -d /sys/class/power_supply/bq27* 2>/dev/null | head -n 1)
if [ -n "$ps" ]; then
    res B01 PASS "fuel gauge (BQ27220)" "present=$(sysrd "$ps/present") $(sysrd "$ps/capacity")% $(( $(num "$ps/voltage_now") / 1000 )) mV $(sysrd "$ps/status") current=$(( $(num "$ps/current_now") / 1000 )) mA"
else res B01 FAIL "fuel gauge (BQ27220)" "no bq27* in /sys/class/power_supply"; fi

# RTC
rn=$(sysrd /sys/class/rtc/rtc0/name)
case "$rn" in rtc-ds1307*) res R01 PASS "RTC rx8130 is rtc0" "$rn $(sysrd /sys/class/rtc/rtc0/date) $(sysrd /sys/class/rtc/rtc0/time)";;
               *) res R01 FAIL "RTC rx8130 is rtc0" "rtc0=$rn";; esac
hc=$(dmesg | grep -i 'setting system clock to' | head -n 1)
[ -n "$hc" ] && res R02 PASS "system clock set from the RTC at boot" "$(echo "$hc" | sed 's/^\[[^]]*\] //')" \
             || res R02 FAIL "system clock set from the RTC at boot" "no hctosys message"
yr=$(date -u +%Y)
[ "$yr" -ge 2026 ] && res R03 PASS "RTC holds a plausible date" "$(date -u '+%F %T') UTC" \
                   || res R03 FAIL "RTC holds a plausible date" "$(date -u '+%F %T') UTC: RTC unset or backup lost"

# audio
card=$(grep -i 'ES8389' /proc/asound/cards | head -n 1)
[ -n "$card" ] && res A01 PASS "sound card ES8389-Audio" "$(echo "$card" | tr -s ' ')" \
               || res A01 FAIL "sound card ES8389-Audio" "$(tr '\n' ' ' < /proc/asound/cards)"
cardno=$(echo "$card" | awk '{print $1}'); cardno=${cardno:-0}
aplay -l 2>/dev/null | grep -q "^card $cardno" && arecord -l 2>/dev/null | grep -q "^card $cardno" \
    && res A02 PASS "playback and capture devices" "" || res A02 FAIL "playback and capture devices" "see logs/asound.txt"

# GPIO expander, power outputs, power-fail handler
grep -qi 'm5ioe1' /sys/kernel/debug/gpio 2>/dev/null && res G01 PASS "I/O expander gpiochip (m5ioe1)" "" \
    || res G01 FAIL "I/O expander gpiochip (m5ioe1)" "not in /sys/kernel/debug/gpio"
po=""; for l in grove_fun ext_usb_gpio_fun ext_5v_out grove_5v_out; do
    [ -e "/sys/class/leds/$l" ] && po="$po $l=$(cat /sys/class/leds/$l/brightness)" || po="$po $l=MISSING"; done
echo "$po" | grep -q MISSING && res G02 FAIL "power-output switches (not toggled)" "$po" || res G02 PASS "power-output switches (not toggled)" "$po"
ls /sys/bus/platform/drivers/*powerfail*/ 2>/dev/null | grep -q powerfail && res G03 PASS "power-fail handler bound" "" \
    || res G03 FAIL "power-fail handler bound" "no device on the powerfail driver"

# USB: the CM0's only USB port (dwc2) feeds an on-board 4-port hub (GL850G).
# Hub ports (Full board, 2026-11-22): 1 Ethernet chip (SR9900), 2 USB-A,
# 3 USB-C on the left side. Expansion UART.
HUBP_A=2; HUBP_C=3
hub=$(usbfind 05e3:0610)
[ -n "$hub" ] && res U01 PASS "USB host: on-board hub (GL850G)" "$hub, $(sysrd "/sys/bus/usb/devices/$hub/maxchild") ports, $(sysrd "/sys/bus/usb/devices/$hub/speed")M" \
              || res U01 FAIL "USB host: on-board hub (GL850G)" "$(usbsnap | tr '\n' ' ')"
eth=$(usbfind 0fe6:9900)
edrv=$(basename "$(readlink /sys/class/net/eth0/device/driver 2>/dev/null)" 2>/dev/null)
[ -n "$eth" ] && [ -e /sys/class/net/eth0 ] && res U03 PASS "Ethernet chip (SR9900) is eth0" "$eth $edrv" \
    || res U03 FAIL "Ethernet chip (SR9900) is eth0" "usb=${eth:-absent} eth0=$([ -e /sys/class/net/eth0 ] && echo yes || echo no) $(lsmod | grep -E '^(cdc_ether|sr9700|sr9800) ' | tr '\n' ' ')"
[ -e /dev/ttyS0 ] && ! systemctl is-active -q serial-getty@ttyS0.service 2>/dev/null \
    && res U02 PASS "expansion UART ttyS0 present, no getty" "" \
    || res U02 FAIL "expansion UART ttyS0 present, no getty" "$(ls /dev/ttyS* /dev/ttyAMA* 2>/dev/null | tr '\n' ' ')$(systemctl is-active serial-getty@ttyS0.service 2>/dev/null)"

# IR
rx=""; tx=""
for r in /sys/class/rc/rc*; do
    [ -e "$r" ] || continue
    drv=$(basename "$(readlink -f "$r/device/driver" 2>/dev/null)")
    l=$(ls "$r" | grep -m1 '^lirc'); [ -n "$l" ] || continue
    case "$drv" in *recv*) rx=/dev/$l;; *tx*) tx=/dev/$l;; esac
done
[ -n "$rx" ] && res IR1 PASS "IR receiver (gpio-ir)" "$rx" || res IR1 FAIL "IR receiver (gpio-ir)" "$(ls /sys/class/rc 2>&1 | tr '\n' ' ')"
[ -n "$tx" ] && res IR2 PASS "IR transmitter (gpio-ir-tx)" "$tx" || res IR2 FAIL "IR transmitter (gpio-ir-tx)" "$(ls /sys/class/rc 2>&1 | tr '\n' ' ')"

# Wi-Fi and Bluetooth (counts only)
if ! on W01 W02; then :
elif [ -e /sys/class/net/wlan0 ]; then
    res W01 PASS "Wi-Fi interface wlan0" "$(dmesg | grep -m1 'brcmfmac: .*Firmware' | sed 's/^\[[^]]*\] //')"
    ip link set wlan0 up 2>/dev/null; sleep 2
    if command -v iw >/dev/null; then nb=$(to 20 iw dev wlan0 scan 2>/dev/null | grep -c '^BSS'); else nb=x; fi
    case "$nb" in
        x) res W02 SKIP "Wi-Fi scan finds networks" "iw not installed";;
        0) res W02 FAIL "Wi-Fi scan finds networks" "0 networks (is an access point nearby?)";;
        *) res W02 PASS "Wi-Fi scan finds networks" "$nb networks";;
    esac
else
    res W01 FAIL "Wi-Fi interface wlan0" "$(dmesg | grep -i brcmf | grep -m3 -iE 'fail|error|timeout' | sed 's/^\[[^]]*\] //' | tr '\n' ' ')"
    res W02 SKIP "Wi-Fi scan finds networks" "no wlan0"
fi
if ! on BT1 BT2; then :
elif [ -e /sys/class/bluetooth/hci0 ] && ! command -v bluetoothctl >/dev/null; then
    res BT1 SKIP "Bluetooth hci0 powers on" "hci0 present; bluetoothctl not installed"
    res BT2 SKIP "Bluetooth scan finds devices" "bluetoothctl not installed"
elif [ -e /sys/class/bluetooth/hci0 ]; then
    to 10 bluetoothctl power on > "$TMP/bt" 2>&1
    pw=$(to 10 bluetoothctl show 2>/dev/null | grep -m1 'Powered:' | tr -d '\t')
    echo "$pw" | grep -q yes && res BT1 PASS "Bluetooth hci0 powers on" "$pw" || res BT1 FAIL "Bluetooth hci0 powers on" "$pw $(clip 120 "$TMP/bt")"
    nd=$(to 15 bluetoothctl --timeout 10 scan on 2>/dev/null | grep -c 'NEW.*Device')
    [ "$nd" -gt 0 ] && res BT2 PASS "Bluetooth scan finds devices" "$nd devices" \
                    || res BT2 FAIL "Bluetooth scan finds devices" "0 devices (is a discoverable device nearby?)"
else
    res BT1 FAIL "Bluetooth hci0 powers on" "no hci0 $(dmesg | grep -m2 -iE 'hci_uart|bluetooth: hci' | tr '\n' ' ')"
    res BT2 SKIP "Bluetooth scan finds devices" "no hci0"
fi

# camera and IMU (Full)
if [ "$EDITION" = full ]; then
    cam=$(ls /sys/bus/i2c/drivers/imx219 2>/dev/null | grep -m1 -- '-0010')
    [ -n "$cam" ] && res C01 PASS "camera IMX219 probed" "$cam $(ls /dev/video* 2>/dev/null | wc -l) video nodes" \
                  || res C01 FAIL "camera IMX219 probed" "$(dmesg | grep -m2 -i imx219 | sed 's/^\[[^]]*\] //' | tr '\n' ' ')"
    # The Raspberry Pi kernel has two unicam drivers (bcm2835-unicam and -legacy); either may bind.
    csi=""; for c in /sys/bus/platform/devices/*.csi; do [ -e "$c/driver/module" ] && csi="$(basename "$(readlink "$c/driver/module")") ${c##*/}"; done
    [ -n "$csi" ] && res C02 PASS "CSI receiver (unicam) bound" "$csi" \
                  || res C02 FAIL "CSI receiver (unicam) bound" "$(lsmod | grep -i unicam | tr '\n' ' ')"
    # Sensor test pattern through CSI-2 and unicam: checks the whole capture path without a scene.
    if ! on C03; then :
    elif command -v camtest >/dev/null; then
        { camtest -l; echo; to 20 camtest -n 10 -p "Color Bars"; } > "$TMP/cam" 2>&1; crc=$?
        redact < "$TMP/cam" > "$LOG/camera.txt"
        cd3="$(grep -E '^(format|frames|bars|error)=' "$TMP/cam" | tr '\n' ' ')"
        [ $crc = 0 ] && res C03 PASS "camera streams the sensor test pattern" "$cd3" \
                     || res C03 FAIL "camera streams the sensor test pattern" "$cd3"
    else res C03 SKIP "camera streams the sensor test pattern" "camtest not installed"; fi
    imu=""; mag=""
    for d in /sys/bus/iio/devices/iio:device*; do
        n=$(sysrd "$d/name"); case "$n" in *bmi270*) imu=$d;; *bmm150*|*bmc150*|*magn*) mag=$d;; esac
    done
    [ -n "$imu" ] && res M01 PASS "IMU BMI270 (iio)" "$(sysrd "$imu/name") accel=$(sysrd "$imu/in_accel_x_raw"),$(sysrd "$imu/in_accel_y_raw"),$(sysrd "$imu/in_accel_z_raw")" \
                  || res M01 FAIL "IMU BMI270 (iio)" "$(dmesg | grep -m2 -i bmi270 | tr '\n' ' ')"
    [ -n "$mag" ] && res M02 PASS "magnetometer BMM150 (iio)" "$(sysrd "$mag/name") $(sysrd "$mag/in_magn_x_raw"),$(sysrd "$mag/in_magn_y_raw"),$(sysrd "$mag/in_magn_z_raw")" \
                  || res M02 FAIL "magnetometer BMM150 (iio)" "$(dmesg | grep -m2 -iE 'bmm150|bmc150' | tr '\n' ' ')"
else
    ! ls /sys/bus/i2c/drivers/imx219 2>/dev/null | grep -q -- '-0010' && res C01 PASS "Lite: no camera bound" "" || res C01 FAIL "Lite: no camera bound" "imx219 bound on a Lite config"
fi

# ================================================================ logs
save dmesg.txt dmesg
save dmesg-err.txt klog 0-4
save journal.txt journalctl -b --no-pager
save cmdline.txt cat /proc/cmdline
[ -n "$CFG" ] && save config.txt cat "$CFG"
save buildinfo.txt cat /etc/buildinfo
save lsmod.txt lsmod
save usb.txt sh -c 'for u in $(ls /sys/bus/usb/devices | grep -E "^[0-9]+-[0-9.]+$|^usb"); do d=/sys/bus/usb/devices/$u; printf "%s %s:%s %sM ports=%s %s / %s\n" "$u" "$(cat $d/idVendor)" "$(cat $d/idProduct)" "$(cat $d/speed)" "$(cat $d/maxchild 2>/dev/null)" "$(cat $d/manufacturer 2>/dev/null)" "$(cat $d/product 2>/dev/null)"; for i in $d/$u:*; do [ -e "$i/driver" ] && echo "  ${i##*/} $(basename $(readlink $i/driver))"; done; done; echo; ls /sys/class/udc 2>/dev/null; cat /sys/class/net/eth0/carrier /sys/class/net/eth0/speed 2>/dev/null'
save units.txt systemctl list-units --all --no-pager
save failed.txt systemctl --failed --no-pager
save deferred.txt cat /sys/kernel/debug/devices_deferred
save gpio.txt cat /sys/kernel/debug/gpio
save i2c-buses.txt i2cdetect -l
save i2c-devices.txt sh -c 'for d in /sys/bus/i2c/devices/*-*; do printf "%s %s %s\n" "${d##*/}" "$(cat $d/name)" "$(basename "$(readlink -f $d/driver)" 2>/dev/null)"; done'
save input.txt cat /proc/bus/input/devices
save asound.txt sh -c 'cat /proc/asound/cards; aplay -l; arecord -l; amixer -c '"$cardno"' contents'
save power_supply.txt sh -c 'cat /sys/class/power_supply/*/uevent'
save rtc.txt sh -c 'grep . /sys/class/rtc/rtc0/* 2>/dev/null; hwclock -r'
save iio.txt sh -c 'for d in /sys/bus/iio/devices/iio:device*; do echo "== $d"; grep -H . $d/name $d/*_raw $d/*_scale 2>/dev/null; done'
save rfkill.txt sh -c 'grep -H . /sys/class/rfkill/*/name /sys/class/rfkill/*/soft /sys/class/rfkill/*/hard 2>/dev/null'
save net.txt sh -c 'ip link; iw reg get'
save interrupts.txt cat /proc/interrupts
save platform-drivers.txt sh -c 'for d in /sys/bus/platform/drivers/*; do for x in "$d"/*; do [ -L "$x" ] && [ "${x##*/}" != module ] && echo "${d##*/} ${x##*/}"; done; done'
# Device tree as the kernel sees it (firmware-merged overlays), without identifiers.
cp -r /sys/firmware/devicetree/base "$TMP/dt" 2>/dev/null && {
    find "$TMP/dt" \( -name serial-number -o -name 'local-mac-address' -o -name 'mac-address' \
         -o -name 'local-bd-address' -o -name bootargs \) -exec rm -f {} \; 2>/dev/null
    tar -C "$TMP" -cf - dt 2>/dev/null | gzip > "$LOG/device-tree.tar.gz"
}
sync

# ================================================================ guided
if [ "$AUTO" = 0 ]; then
    echo; echo "== Guided checks: y=works n=fails s=skip"
    on H01 && manual H01 "LCD: picture correct" "LCD: text sharp, upright, not mirrored, colours right?"

    if ! on H02; then :
    elif [ -n "$bl" ]; then
        b0=$(cat "$bl/brightness"); mx=$(cat "$bl/max_brightness")
        echo "Backlight: dim, off, full, then back"
        echo $((mx / 10)) > "$bl/brightness"; sleep 2
        echo 0 > "$bl/brightness"; sleep 2
        echo "$mx" > "$bl/brightness"; sleep 2
        echo "$b0" > "$bl/brightness"
        manual H02 "backlight brightness control" "Did it dim, go dark, go bright?"
    else res H02 SKIP "backlight brightness control" "no backlight device"; fi

    if on H03; then
        want="the quick brown fox 0123456789"
        echo "Type exactly: $want"; printf '> '; read -r got || got=""
        [ "$got" = "$want" ] && res H03 PASS "keyboard: letters, digits, space" "" \
                             || { res H03 FAIL "keyboard: letters, digits, space" "typed: $got"; }
    fi
    if on H04; then
        want="ABC Xyz"
        echo "Type with Shift: $want"; printf '> '; read -r got || got=""
        [ "$got" = "$want" ] && res H04 PASS "keyboard: Shift" "" || res H04 FAIL "keyboard: Shift" "typed: $got"
    fi
    if on H05; then
        want='!@#$-_=+/.,:;?'
        echo "Type with Sym: $want"; printf '> '; read -r got || got=""
        [ "$got" = "$want" ] && res H05 PASS "keyboard: Sym layer (keymap)" "" || res H05 FAIL "keyboard: Sym layer (keymap)" "typed: $got"
    fi
    on H06 && manual H06 "keyboard: every key" "Did every key you tried work?"

    if ! on H07 H08 H09; then :
    elif [ -n "$card" ]; then
      if on H07; then
        echo "Speaker: two short tones"
        to 15 speaker-test -D "plughw:$cardno" -c 2 -t sine -f 660 -l 1 > "$LOG/speaker-test.txt" 2>&1
        manual H07 "speaker" "Heard the tones from the speaker?"
      fi
      if on H08; then
        ask "Headphones to test? (y=plug them in now)"
        if [ "$a" = y ]; then
            sleep 2
            to 15 speaker-test -D "plughw:$cardno" -c 2 -t sine -f 660 -l 1 > "$LOG/speaker-test-hp.txt" 2>&1
            manual H08 "headphones (jack detect)" "Tones in the headphones, speaker silent?"
        else res H08 SKIP "headphones (jack detect)" "no headphones"; fi
      fi
      if on H09; then
        echo "Microphone: speak for 4 s after Enter"; pause "Ready"
        to 8 arecord -D "plughw:$cardno" -d 4 -f S16_LE -r 16000 -c 1 "$TMP/mic.wav" > "$LOG/arecord.txt" 2>&1
        # peak of the 16-bit samples after the 44-byte header (busybox od: -d unsigned, offset first)
        peak=$(dd if="$TMP/mic.wav" bs=44 skip=1 2>/dev/null | od -v -d \
               | awk '{ for (i = 2; i <= NF; i++) { v = $i; if (v > 32767) v -= 65536; if (v < 0) v = -v; if (v > m) m = v } }
                      END { print m + 0 }')
        echo "peak level $peak/32767; playing it back"
        to 10 aplay -D "plughw:$cardno" "$TMP/mic.wav" > /dev/null 2>&1
        manual H09 "microphone (recording played back)" "Heard your voice?" "peak=$peak/32767"
      fi
    else
        for i in H07 H08 H09; do res "$i" SKIP "audio" "no sound card"; done
    fi

    if ! on H10; then :
    elif [ -n "$ps" ]; then
        # The charger can take several seconds to start after the supply is plugged
        # in (seen: still Discharging at -6 mA after 5 s): wait up to 15 s each way.
        pause "Unplug USB power"; i=0
        while :; do s1=$(sysrd "$ps/status"); [ "$s1" = Discharging ] || [ $i -ge 15 ] && break; sleep 1; i=$((i + 1)); done
        c1=$(sysrd "$ps/current_now")
        pause "Plug USB power back in"; i=0
        while :; do sleep 1; i=$((i + 1)); s2=$(sysrd "$ps/status"); [ "$s2" != Discharging ] || [ $i -ge 15 ] && break; done
        c2=$(sysrd "$ps/current_now")
        [ "$s1" = Discharging ] && [ "$s2" != Discharging ] && res H10 PASS "battery: charge state follows USB power" "unplugged=$s1 ($c1 uA) plugged=$s2 ($c2 uA)" \
            || res H10 FAIL "battery: charge state follows USB power" "unplugged=$s1 ($c1 uA) plugged=$s2 ($c2 uA)"
    else res H10 SKIP "battery: charge state follows USB power" "no fuel gauge"; fi

    if ! on H11; then :
    elif [ "$EDITION" = full ] && [ -n "$imu" ]; then
        pause "Lay the board flat, screen up"
        x1=$(sysrd "$imu/in_accel_x_raw"); y1=$(sysrd "$imu/in_accel_y_raw"); z1=$(sysrd "$imu/in_accel_z_raw")
        pause "Stand it on its long edge"
        x2=$(sysrd "$imu/in_accel_x_raw"); y2=$(sysrd "$imu/in_accel_y_raw"); z2=$(sysrd "$imu/in_accel_z_raw")
        v=$(awk -v a="$x1" -v b="$y1" -v c="$z1" -v d="$x2" -v e="$y2" -v f="$z2" 'function ab(x){return x<0?-x:x}
            BEGIN { m = ab(a); if (ab(b) > m) m = ab(b); if (ab(c) > m) m = ab(c)
                    print (m > 0 && ab(d-a) + ab(e-b) + ab(f-c) > m / 2) ? "ok" : "no" }')
        [ "$v" = ok ] && res H11 PASS "IMU follows orientation" "flat=$x1,$y1,$z1 edge=$x2,$y2,$z2" \
                      || res H11 FAIL "IMU follows orientation" "flat=$x1,$y1,$z1 edge=$x2,$y2,$z2"
    else res H11 SKIP "IMU follows orientation" "$EDITION edition or no IMU"; fi

    if ! on H15 H16; then :
    elif [ "$EDITION" = full ] && command -v camtest >/dev/null; then
        fb=/dev/fb_lcd; [ -e "$fb" ] || fb=/dev/fb0
        pause "Camera preview on the LCD for 10 s. Aim the camera at something bright"
        to 25 camtest -a -t 10 -f "$fb" -o "$LOG/camera.ppm" > "$TMP/camp" 2>&1; crc=$?
        redact < "$TMP/camp" >> "$LOG/camera.txt"
        cp="$(grep -E '^(frames|mean|error)=' "$TMP/camp" | tr '\n' ' ')"
        a=n
        if [ $crc = 0 ]; then manual H15 "camera: live picture on the LCD" "Did the LCD show the camera's view, following the board?" "$cp"
        else res H15 FAIL "camera: live picture on the LCD" "$cp"; fi
        if [ "$a" = y ]; then
            ask "Was it upright and not mirrored?"
            case "$a" in y) res H16 PASS "camera: picture orientation" "upright";;
                         n) printf 'How was it (rotated 90/180, mirrored)? '; read -r nt || nt=""; res H16 FAIL "camera: picture orientation" "$nt";;
                         *) res H16 SKIP "camera: picture orientation" "";; esac
        fi
    else res H15 SKIP "camera: live picture on the LCD" "$EDITION edition or no camtest"; fi

    a=s; on H12 && ask "IR remote at hand? (y=point it at the board)"
    if ! on H12; then :
    elif [ "$a" = y ] && [ -n "$rx" ]; then
        echo "Press remote buttons for 5 s"
        to 5 cat "$rx" > "$TMP/ir.bin" 2>/dev/null
        nir=$(wc -c < "$TMP/ir.bin")
        [ "$nir" -gt 0 ] && res H12 PASS "IR receiver gets a remote" "$nir bytes of samples" \
                         || res H12 FAIL "IR receiver gets a remote" "no samples in 5 s"
    else res H12 SKIP "IR receiver gets a remote" "no remote"; fi

    # IR LED: send NEC remote-control frames and listen with the board's own
    # receiver (reflections reach it). A receiver rejects a continuous carrier,
    # so real frames with gaps are sent. Without an echo, ask about a phone camera.
    if ! on H13; then :
    elif [ -n "$tx" ]; then
        pause "IR: hold the board 10 to 30 cm from a wall, top edge facing it"
        irframe > "$TMP/nec.bin"
        lb=""; if [ -n "$rx" ]; then cat "$rx" > "$TMP/irloop" 2>/dev/null & lb=$!; fi
        sleep 0.3; n2=0; : > "$TMP/irtx.err"
        while [ $n2 -lt 10 ]; do cat "$TMP/nec.bin" > "$tx" 2>>"$TMP/irtx.err"; sleep 0.1; n2=$((n2 + 1)); done
        sleep 0.5; [ -n "$lb" ] && { kill "$lb" 2>/dev/null; wait "$lb" 2>/dev/null; }
        nlb=$(( $(wc -c < "$TMP/irloop" 2>/dev/null || echo 0) / 4 ))
        if [ "$nlb" -ge 200 ]; then
            res H13 PASS "IR transmitter (own receiver gets its frames)" "10 NEC frames sent, $nlb samples received"
        else
            ask "No echo ($nlb samples). Phone camera at hand? (y=film the IR LED)"
            if [ "$a" = y ]; then
                echo "Sending for ~3 s"
                n2=0; while [ $n2 -lt 30 ]; do cat "$TMP/nec.bin" > "$tx" 2>>"$TMP/irtx.err"; sleep 0.04; n2=$((n2 + 1)); done
                manual H13 "IR transmitter (seen by a phone camera)" "Saw the IR LED flicker on the phone?" "echo: $nlb samples $(clip 100 "$TMP/irtx.err")"
            else res H13 FAIL "IR transmitter (own receiver gets its frames)" "$nlb samples received $(clip 100 "$TMP/irtx.err")"; fi
        fi
    else res H13 SKIP "IR transmitter" "no transmitter device"; fi

    # Ethernet: link, then a DHCP lease (udhcpc with no script: the address is not configured)
    a=s; on H17 && ask "Ethernet cable to a router or switch at hand?"
    if ! on H17; then :
    elif [ "$a" = y ] && [ -e /sys/class/net/eth0 ]; then
        ip link set eth0 up 2>/dev/null
        pause "Plug the cable into the RJ45 port"
        i=0; while [ $i -lt 15 ] && [ "$(sysrd /sys/class/net/eth0/carrier)" != 1 ]; do sleep 1; i=$((i + 1)); done
        if [ "$(sysrd /sys/class/net/eth0/carrier)" = 1 ]; then
            sp=$(sysrd /sys/class/net/eth0/speed); dx=$(sysrd /sys/class/net/eth0/duplex)
            if to 20 udhcpc -i eth0 -n -q -t 4 -T 3 -s /bin/true > "$TMP/dhcp" 2>&1; then
                res H17 PASS "Ethernet: link and DHCP lease" "link after ${i}s ${sp}M $dx, lease obtained"
            else
                res H17 FAIL "Ethernet: link and DHCP lease" "link after ${i}s ${sp}M $dx, no DHCP lease (is a DHCP server on that network?)"
            fi
        else res H17 FAIL "Ethernet: link and DHCP lease" "no carrier in 15 s"; fi
    elif [ "$a" = y ]; then res H17 FAIL "Ethernet: link and DHCP lease" "no eth0"
    else res H17 SKIP "Ethernet: link and DHCP lease" "no cable"; fi

    # USB-A: a thumb drive enumerates, is read (read only), and goes away when removed
    a=s; on H18 H19 && ask "USB thumb drive at hand? (it is only read)"
    if ! on H18 H19; then :
    elif [ "$a" = y ]; then
        usbsnap > "$TMP/usb0"
        pause "Insert it into the USB-A port"
        if usbwait 20; then
            ua="$(usbdesc "$nu")"; blk=""; i=0
            case "$nu" in "$hub.$HUBP_A"|"$hub.$HUBP_A".*) ;; *) ua="$ua (expected hub port $HUBP_A, $hub.$HUBP_A: wrong port?)";; esac
            while [ -z "$blk" ] && [ $i -lt 10 ]; do
                for b in /sys/block/sd*; do [ -e "$b" ] && readlink -f "$b" | grep -q "/$nu/" && blk=${b##*/}; done
                [ -z "$blk" ] && { sleep 1; i=$((i + 1)); }
            done
            if [ -n "$blk" ]; then
                t0=$(upt); dd if="/dev/$blk" of=/dev/null bs=1M count=32 2>/dev/null; rd=$?; t1=$(upt)
                mbs=$(awk -v a="$t0" -v b="$t1" 'BEGIN { d = b - a; printf "%.1f", (d > 0 ? 32 / d : 0) }')
                [ $rd = 0 ] && res H18 PASS "USB-A: thumb drive enumerates and reads" "$ua /dev/$blk 32 MB at $mbs MB/s" \
                            || res H18 FAIL "USB-A: thumb drive enumerates and reads" "$ua /dev/$blk read error"
            else res H18 FAIL "USB-A: thumb drive enumerates and reads" "$ua: no block device"; fi
            pause "Remove the drive"
            i=0; while [ $i -lt 10 ] && [ -e "/sys/bus/usb/devices/$nu" ]; do sleep 1; i=$((i + 1)); done
            [ -e "/sys/bus/usb/devices/$nu" ] && res H19 FAIL "USB-A: removal detected" "$nu still present" \
                                               || res H19 PASS "USB-A: removal detected" "$nu gone"
        else res H18 FAIL "USB-A: thumb drive enumerates and reads" "no new USB device in 20 s"; fi
    else res H18 SKIP "USB-A: thumb drive enumerates and reads" "no drive"; fi

    # USB-C on the left side (hub port 3): a device there enumerates. Any device will do;
    # it may already be plugged in.
    a=s; on H20 && ask "USB-C device or adapter at hand? (for the left USB-C port)"
    if ! on H20; then :
    elif [ "$a" = y ]; then
        pause "Plug it into the USB-C port on the left"
        usbc() { usbsnap | grep -m1 -xE "$(echo "$hub.$HUBP_C" | sed 's/\./\\./g')(\\..*)?"; }
        i=0; nu=$(usbc); while [ -z "$nu" ] && [ $i -lt 20 ]; do sleep 1; i=$((i + 1)); nu=$(usbc); done
        if [ -n "$nu" ]; then res H20 PASS "USB-C (left): device enumerates" "$(usbdesc "$nu")"
        else note; res H20 FAIL "USB-C (left): device enumerates" "nothing on hub port $HUBP_C ($hub.$HUBP_C) in 20 s; connected: $(usbsnap | tr '\n' ' ') $nt"; fi
        pause "Unplug it"
    else res H20 SKIP "USB-C (left): device enumerates" "no device"; fi

    # Caps on the expansion port (one at a time; power the board off before
    # inserting or removing one). captest reads each chip's identification
    # register with the pins the vendor's Cap applications use; the Cap's 5 V
    # supply is ext_5v_out, restored afterwards.
    capled=/sys/class/leds/ext_5v_out/brightness
    capon() { cap0=$(sysrd "$capled"); echo 1 > "$capled" 2>/dev/null; sleep 1; }
    capoff() { echo "${cap0:-0}" > "$capled" 2>/dev/null; }
    capt() { to 10 captest "$@" > "$TMP/cap.out" 2>&1; crc=$?; cat "$TMP/cap.out" >> "$LOG/caps.txt"; cout=$(clip 160 "$TMP/cap.out"); return $crc; }
    a=s; on X01 X02 && command -v captest >/dev/null && ask "Is a Cap CC1101 attached?"
    if ! on X01 X02; then :
    elif [ "$a" = y ]; then
        capon
        capt cc1101 && res X01 PASS "Cap CC1101: CC1101 sub-GHz radio answers" "$cout" \
                    || res X01 FAIL "Cap CC1101: CC1101 sub-GHz radio answers" "$cout"
        # The NFC reader is on chip select 2 (GPIO22), enabled on demand: on the
        # LoRa Cap GPIO22 is the radio's BUSY line, so nothing claims it at boot.
        ov=""
        if [ ! -e /dev/spidev0.2 ] && [ -n "$MNT" ] && command -v dtoverlay >/dev/null; then
            dtoverlay -d "$MNT/overlays" spi0-spidev2-gpio22-overlay 2>>"$LOG/caps.txt" && ov=1
            i=0; while [ ! -e /dev/spidev0.2 ] && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
        fi
        if [ ! -e /dev/spidev0.2 ]; then res X02 FAIL "Cap CC1101: ST25R3916 NFC reader answers" "no /dev/spidev0.2 (spi0-spidev2-gpio22-overlay not applied)"
        elif capt st25r3916; then res X02 PASS "Cap CC1101: ST25R3916 NFC reader answers" "$cout"
        else res X02 FAIL "Cap CC1101: ST25R3916 NFC reader answers" "$cout"; fi
        [ -n "$ov" ] && dtoverlay -r spi0-spidev2-gpio22-overlay 2>>"$LOG/caps.txt"
        capoff
    elif [ "$a" = n ]; then res X01 SKIP "Cap CC1101" "not attached"
    else res X01 SKIP "Cap CC1101" "$([ "$AUTO" = 1 ] && echo 'auto mode' || echo 'skipped')"; fi

    a=s; on X03 X04 X05 && command -v captest >/dev/null && ask "Is a Cap LoRa-1262 attached? (antenna fitted)"
    if ! on X03 X04 X05; then :
    elif [ "$a" = y ]; then
        capon
        capt sx1262 && res X03 PASS "Cap LoRa-1262: SX1262 LoRa radio answers" "$cout" \
                    || res X03 FAIL "Cap LoRa-1262: SX1262 LoRa radio answers" "$cout"
        # The Cap's I/O expander (PI4IOE5V6408, antenna switch) on the board's i2c-1
        v=$(i2cget -y 1 0x43 0x01 2>&1); echo "pi4io 0x43 reg 0x01: $v" >> "$LOG/caps.txt"
        case "$v" in 0x*) res X04 PASS "Cap LoRa-1262: I/O expander at i2c-1 0x43" "reg 0x01 = $v";;
                     *) res X04 FAIL "Cap LoRa-1262: I/O expander at i2c-1 0x43" "$v";; esac
        # GNSS receiver: NMEA sentences on the expansion UART (ttyS0, 115200 8N1),
        # sent from power-up, before any fix.
        if stty -F /dev/ttyS0 115200 raw -echo 2>/dev/null; then
            to 6 cat /dev/ttyS0 > "$TMP/nmea" 2>/dev/null
            head -n 20 "$TMP/nmea" >> "$LOG/caps.txt"
            nn=$(grep -c '^\$G[A-Z][A-Z][A-Z][A-Z],' "$TMP/nmea")
            [ "$nn" -gt 0 ] && res X05 PASS "Cap LoRa-1262: GNSS sends NMEA on ttyS0" "$nn sentences in 6 s, e.g. $(grep -m1 '^\$G' "$TMP/nmea" | cut -c1-6)" \
                            || res X05 FAIL "Cap LoRa-1262: GNSS sends NMEA on ttyS0" "no NMEA in 6 s ($(wc -c < "$TMP/nmea") bytes)"
        else res X05 FAIL "Cap LoRa-1262: GNSS sends NMEA on ttyS0" "cannot configure /dev/ttyS0"; fi
        capoff
    elif [ "$a" = n ]; then res X03 SKIP "Cap LoRa-1262" "not attached"
    else res X03 SKIP "Cap LoRa-1262" "$([ "$AUTO" = 1 ] && echo 'auto mode' || echo 'skipped')"; fi

    a=-; if on H14; then echo "RTC time now (UTC): $(date -u '+%F %H:%M')"; ask "Is that the right UTC time (+-2 min)?"; fi
    case "$a" in
        -) ;;
        y) res H14 PASS "RTC keeps the time" "$(date -u '+%F %T')";;
        n) printf 'Enter UTC time YYYY-MM-DD HH:MM (Enter=skip): '; read -r nt || nt=""
           if [ -n "$nt" ] && date -u -s "$nt" >/dev/null 2>&1 && hwclock -u -w; then
               res H14 FAIL "RTC keeps the time" "was wrong; RTC set to $nt: power off fully and run again"
           else res H14 FAIL "RTC keeps the time" "was wrong; not set"; fi;;
        *) res H14 SKIP "RTC keeps the time" "";;
    esac
    a=-; on E01 && ask "This board is a Cardputer Zero $EDITION?"
    case "$a" in -) ;;
                 y) res E01 PASS "edition matches the board" "$EDITION";;
                 n) res E01 FAIL "edition matches the board" "detected as $EDITION";;
                 *) res E01 SKIP "edition matches the board" "";; esac
    printf 'Anything else to note? (Enter=none): '; read -r nt || nt=""
    [ -n "$nt" ] && SEL="" && res N01 INFO "tester note" "$nt"
fi

cat >> "$R" <<EOF

**Summary:** $npass pass, $nfail fail, $nskip skipped, $ninfo info. System time at end: $(date -u '+%F %T') UTC.
Logs: \`logs/\` (identifiers redacted).
EOF
sync
echo "== $npass pass, $nfail fail, $nskip skip"
echo "Report: $OUT"
echo "Safe to power off (type: poweroff)"
# Exit status: 0 no check failed, 1 at least one failed, 2 setup error.
[ "$nfail" = 0 ] || exit 1
