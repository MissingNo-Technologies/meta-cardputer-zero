#!/bin/sh
# SPDX-License-Identifier: MIT
# Detect the Cardputer Zero edition at boot and, on the Full, enable its camera
# and IMU by applying their device-tree overlays at runtime. The
# Lite has neither, so its device tree never describes them and no driver
# probes for missing hardware. Detection: the Full's BMI270 IMU answers on
# i2c-1 at 0x68 with chip id 0x24 (the camera comes with it).
# Writes "full" or "lite" to /run/cardputer-zero/edition.
set -u
RUN=/run/cardputer-zero
OVERLAYS="imx219 bmi270_bmm150_overlay"
BOOTDEV=/dev/mmcblk0p1
mkdir -p "$RUN"

# i2c-1 appears when its controller driver binds: wait for it (at most 10 s).
i=0
while [ ! -e /dev/i2c-1 ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
id=$(i2ctransfer -f -y 1 w1@0x68 0x00 r1 2>/dev/null || true)
if [ "$id" = 0x24 ]; then edition=full; else edition=lite; fi
echo "$edition" > "$RUN/edition"
echo "edition: $edition (BMI270 chip id at i2c-1 0x68: ${id:-none})"
[ "$edition" = full ] || exit 0

# The overlays are on the boot partition, as for the firmware.
mnt=$(awk -v d="$BOOTDEV" '$1 == d { print $2; exit }' /proc/mounts)
own=""
if [ -z "$mnt" ]; then
    mnt="$RUN/boot"; mkdir -p "$mnt"
    mount -t vfat -o ro "$BOOTDEV" "$mnt" || { echo "cannot mount $BOOTDEV" >&2; exit 1; }
    own=1
fi
# dtoverlay (raspi-utils) processes an overlay as the firmware does (its
# parameters, dormant fragments, target overrides) before handing it to the
# kernel through configfs: the camera overlay needs that.
rc=0
applied=$(dtoverlay -l 2>/dev/null)
for o in $OVERLAYS; do
    echo "$applied" | grep -q ":  *$o\b" && continue
    if dtoverlay -d "$mnt/overlays" "$o"; then
        echo "overlay $o: applied"
    else
        echo "overlay $o: failed" >&2; rc=1
    fi
done
[ -n "$own" ] && umount "$mnt"
exit $rc
