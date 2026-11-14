# Pinned vendor tree, same commit as the vendor Raspberry Pi OS image
# (CardputerZero/pi-gen 5f4c44f -> driver_commit 7551854), shared by every
# recipe built from it, so the modules, the overlays that bind them and the
# files they load cannot drift apart.
SRC_URI = "git://github.com/m5stack/m5stack-linux-dtoverlays.git;protocol=https;branch=main"
SRCREV = "75518549a2640486f5d13ea72ca4935b198d7c20"
PV = "0.5+git"
HOMEPAGE = "https://github.com/m5stack/m5stack-linux-dtoverlays"

# The vendor tree declares a single license, the kernel's COPYING (GPL-2.0),
# for everything it ships, including the data files (LCD init sequence,
# BMI270 configuration blob, keymap) and fb_load.c, which carry no per-file
# notice (not confirmed by the vendor, in particular for the BMI270 blob,
# which comes from Bosch).
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://COPYING;md5=bbea815ee2795b2f4230826c0c6b8814"

COMPATIBLE_MACHINE = "cardputer-zero"
PACKAGE_ARCH = "${MACHINE_ARCH}"
