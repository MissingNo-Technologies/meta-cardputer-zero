SUMMARY = "Cardputer Zero edition detection: enables the Full's camera and IMU at boot"
DESCRIPTION = "One image for both editions: config.txt has no camera or IMU overlay, \
and at boot this service detects the Full (its BMI270 IMU) and applies the IMX219 \
and BMI270/BMM150 overlays at runtime with dtoverlay; their drivers then load. \
The result is in /run/cardputer-zero/edition."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://cardputer-zero-edition.sh file://cardputer-zero-edition.service"
S = "${UNPACKDIR}"

inherit systemd

COMPATIBLE_MACHINE = "cardputer-zero"
PACKAGE_ARCH = "${MACHINE_ARCH}"

do_install() {
    install -d ${D}${sbindir}
    install -m 0755 ${S}/cardputer-zero-edition.sh ${D}${sbindir}/cardputer-zero-edition
    if ${@bb.utils.contains('DISTRO_FEATURES', 'systemd', 'true', 'false', d)}; then
        install -d ${D}${systemd_system_unitdir}
        sed -e 's|@SBINDIR@|${sbindir}|' ${S}/cardputer-zero-edition.service \
            > ${D}${systemd_system_unitdir}/cardputer-zero-edition.service
        chmod 0644 ${D}${systemd_system_unitdir}/cardputer-zero-edition.service
    fi
}

SYSTEMD_SERVICE:${PN} = "cardputer-zero-edition.service"
RDEPENDS:${PN} = "i2c-tools raspi-utils"
