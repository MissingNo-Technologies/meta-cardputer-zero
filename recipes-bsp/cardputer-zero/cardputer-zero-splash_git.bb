SUMMARY = "Vendor boot splash loader for the Cardputer Zero LCD"
DESCRIPTION = "fb_load shows a logo on the LCD from early boot and keeps the DRM \
device open until the vendor launcher starts (paths hard-coded in fb_load.c). \
Product policy, not required by the hardware: no image installs it."

require cardputer-zero-src.inc

inherit systemd

do_compile() {
    ${CC} ${CFLAGS} ${LDFLAGS} -o ${B}/fb_load ${S}/modules/st7789v-1.0/fb_load.c
}

do_install() {
    install -d ${D}${sbindir}
    install -m 0755 ${B}/fb_load ${D}${sbindir}/fb_load
    if ${@bb.utils.contains('DISTRO_FEATURES', 'systemd', 'true', 'false', d)}; then
        install -d ${D}${systemd_system_unitdir}
        install -m 0644 ${S}/modules/st7789v-1.0/fb_load.service ${D}${systemd_system_unitdir}/
    fi
}

SYSTEMD_SERVICE:${PN} = "fb_load.service"
RDEPENDS:${PN} = "cardputer-zero-firmware cardputer-zero-udev-rules"
