SUMMARY = "Cardputer Zero hardware test"
DESCRIPTION = "hwtest: automatic and guided checks of the board support on a \
Cardputer Zero (LCD, keyboard, audio, battery, RTC, IR, Wi-Fi, Bluetooth, \
Ethernet, USB, camera, IMU, expansion-port Caps), with a report on the boot \
partition to read on a PC. camtest captures from the camera with plain V4L2; \
captest identifies the chips of a Cap over spidev. A bench tool: no image \
of this layer installs it; see docs/hardware-testing.md."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://hwtest.sh file://camtest.c file://captest.c file://cardputer-zero-hwtest.service"
S = "${UNPACKDIR}"

inherit systemd

COMPATIBLE_MACHINE = "cardputer-zero"
PACKAGE_ARCH = "${MACHINE_ARCH}"

do_compile() {
    ${CC} ${CFLAGS} ${LDFLAGS} -Wall -Wextra -o camtest ${S}/camtest.c -lm
    ${CC} ${CFLAGS} ${LDFLAGS} -Wall -Wextra -o captest ${S}/captest.c
}

do_install() {
    install -D -m 0755 ${S}/hwtest.sh ${D}${bindir}/hwtest
    install -D -m 0755 ${B}/camtest ${D}${bindir}/camtest
    install -D -m 0755 ${B}/captest ${D}${bindir}/captest
    if ${@bb.utils.contains('DISTRO_FEATURES', 'systemd', 'true', 'false', d)}; then
        install -d ${D}${systemd_system_unitdir}
        sed -e 's|@BINDIR@|${bindir}|' ${S}/cardputer-zero-hwtest.service \
            > ${D}${systemd_system_unitdir}/cardputer-zero-hwtest.service
        chmod 0644 ${D}${systemd_system_unitdir}/cardputer-zero-hwtest.service
    fi
}

# Enabled, but only runs with cardputer.hwtest=auto on the kernel command line.
SYSTEMD_SERVICE:${PN} = "cardputer-zero-hwtest.service"

RDEPENDS:${PN} = "cardputer-zero-keymap kmod kbd i2c-tools alsa-utils-aplay alsa-utils-speaker-test alsa-utils-amixer"
# Wi-Fi and Bluetooth checks are skipped without them.
RRECOMMENDS:${PN} = "iw bluez5"
