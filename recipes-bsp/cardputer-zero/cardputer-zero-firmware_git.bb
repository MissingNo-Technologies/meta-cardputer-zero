SUMMARY = "M5Stack Cardputer Zero firmware data"
DESCRIPTION = "The LCD's init sequence (loaded by the panel-mipi-dbi driver) and \
the BMI270 IMU configuration blob, from the vendor tree."

require cardputer-zero-src.inc

do_compile[noexec] = "1"

do_install() {
    install -d ${D}${nonarch_base_libdir}/firmware
    install -m 0644 "${S}/modules/st7789v-1.0/cardputerzero,st7789v_lcd.bin" ${D}${nonarch_base_libdir}/firmware/
    install -m 0644 ${S}/modules/imu-1.0/bmi270-init-data.fw ${D}${nonarch_base_libdir}/firmware/
}

FILES:${PN} = "${nonarch_base_libdir}/firmware"
