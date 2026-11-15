SUMMARY = "M5Stack Cardputer Zero udev rules"
DESCRIPTION = "The vendor's udev rules and tmpfiles for the LCD, the keyboard and \
the LEDs, and the systemd-backlight mask the vendor image uses."

require cardputer-zero-src.inc

inherit useradd

do_compile[noexec] = "1"

do_install() {
    install -d ${D}${nonarch_base_libdir}/udev/rules.d
    install -m 0644 ${S}/modules/st7789v-1.0/99-cardputer-zero-lcd.rules ${D}${nonarch_base_libdir}/udev/rules.d/
    install -m 0644 ${S}/modules/tca8418-1.0/99-cardputer-zero-keyboard.rules ${D}${nonarch_base_libdir}/udev/rules.d/
    install -m 0644 ${S}/modules/CardputerZero/60-cardputerzero-leds.rules ${D}${nonarch_base_libdir}/udev/rules.d/
    install -d ${D}${nonarch_libdir}/tmpfiles.d
    install -m 0644 ${S}/modules/CardputerZero/cardputerzero-leds.conf ${D}${nonarch_libdir}/tmpfiles.d/
    if ${@bb.utils.contains('DISTRO_FEATURES', 'systemd', 'true', 'false', d)}; then
        # The vendor image masks systemd-backlight for the LCD backlight (the
        # driver owns brightness; restoring a saved 0 would leave the LCD dark).
        install -d ${D}${sysconfdir}/systemd/system
        ln -sf /dev/null ${D}${sysconfdir}/systemd/system/systemd-backlight@backlight:backlight.service
    fi
}

# The LED/framebuffer rules hand these lines to group "gpio".
USERADD_PACKAGES = "${PN}"
GROUPADD_PARAM:${PN} = "--system gpio"

FILES:${PN} += " \
    ${nonarch_base_libdir}/udev/rules.d \
    ${nonarch_libdir}/tmpfiles.d \
    ${sysconfdir}/systemd/system \
"
