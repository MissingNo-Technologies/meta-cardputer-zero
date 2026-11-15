SUMMARY = "Console keymap for the Cardputer Zero keyboard's Sym layer, loaded at boot"
DESCRIPTION = "Maps the Sym-layer carrier keycodes to the printed symbols \
(keycode 71 = minus, ...): without it the built-in keyboard types no symbol on \
the console (Sym+R acts as Home). A udev rule loads it when the keyboard \
appears; a systemd-vconsole-setup drop-in applies it again after the service."

require cardputer-zero-src.inc

SRC_URI += "file://90-cardputer-zero-keymap.rules file://cardputer-zero-keymap.conf"

do_compile[noexec] = "1"

do_install() {
    install -d ${D}${datadir}/keymaps ${D}${nonarch_base_libdir}/udev/rules.d
    install -m 0644 ${S}/modules/tca8418-1.0/tca8418_keypad_m5stack_keymap.map ${D}${datadir}/keymaps/
    sed -e 's|@BINDIR@|${bindir}|' -e 's|@DATADIR@|${datadir}|' \
        ${UNPACKDIR}/90-cardputer-zero-keymap.rules \
        > ${D}${nonarch_base_libdir}/udev/rules.d/90-cardputer-zero-keymap.rules
    chmod 0644 ${D}${nonarch_base_libdir}/udev/rules.d/90-cardputer-zero-keymap.rules
    if ${@bb.utils.contains('DISTRO_FEATURES', 'systemd', 'true', 'false', d)}; then
        # systemd-vconsole-setup reloads a keymap after udev: reapply ours after it.
        install -d ${D}${systemd_system_unitdir}/systemd-vconsole-setup.service.d
        sed -e 's|@BINDIR@|${bindir}|' -e 's|@DATADIR@|${datadir}|' \
            ${UNPACKDIR}/cardputer-zero-keymap.conf \
            > ${D}${systemd_system_unitdir}/systemd-vconsole-setup.service.d/cardputer-zero-keymap.conf
        chmod 0644 ${D}${systemd_system_unitdir}/systemd-vconsole-setup.service.d/cardputer-zero-keymap.conf
    fi
}

FILES:${PN} = " \
    ${datadir}/keymaps/tca8418_keypad_m5stack_keymap.map \
    ${nonarch_base_libdir}/udev/rules.d/90-cardputer-zero-keymap.rules \
    ${systemd_system_unitdir}/systemd-vconsole-setup.service.d \
"
RDEPENDS:${PN} = "kbd"
