SUMMARY = "M5Stack Cardputer Zero board drivers (vendor out-of-tree kernel modules)"
DESCRIPTION = "LCD panel (ST7789V via MIPI-DBI), PWM backlight, TCA8418 keyboard with \
Sym/Fn layers, ES8389 codec and sound card, BQ27220 fuel gauge, M5IOE1 I/O \
expander, power-fail handler, SPI CS forwarder, BMI270/BMM150 IMU. Built from \
the same pinned commit as the vendor image (driver_commit 7551854)."

require recipes-bsp/cardputer-zero/cardputer-zero-src.inc

inherit module

# Module directories, as built by the vendor Makefiles with
# CONFIG_CARDPUTERO_V0_5=y (hardware v0.5 = both shipping editions).
CARDPUTER_MODULE_DIRS = " \
    modules/m5ioe1-1.0 \
    modules/st7789v-1.0 \
    modules/tca8418-1.0 \
    modules/es8389-1.0 \
    modules/bq27220-1.0 \
    modules/CardputerZero \
    modules/imu-1.0/bmi270 \
    modules/imu-1.0/magnetometer \
"
CARDPUTER_MAKE_VARS = "CONFIG_CARDPUTERO_V0_5=y \
    CONFIG_BMI270=m CONFIG_BMI270_I2C=m \
    CONFIG_BMC150_MAGN=m CONFIG_BMC150_MAGN_BMI270=m CONFIG_BMC150_MAGN_I2C=m"

do_compile() {
    unset CFLAGS CPPFLAGS CXXFLAGS LDFLAGS
    for d in ${CARDPUTER_MODULE_DIRS}; do
        oe_runmake -C ${STAGING_KERNEL_DIR} O=${STAGING_KERNEL_BUILDDIR} \
            M=${S}/$d ${CARDPUTER_MAKE_VARS} \
            CC="${KERNEL_CC}" LD="${KERNEL_LD}" AR="${KERNEL_AR}" OBJCOPY="${KERNEL_OBJCOPY}" \
            modules
    done
}

do_install() {
    # MODLIB as in oe-core module.bbclass: Kbuild hardcodes /lib/modules under
    # INSTALL_MOD_PATH, which gives /usr/lib/lib/modules with usrmerge.
    # No INSTALL_MOD_STRIP: packaging strips and keeps the symbols in -dbg.
    for d in ${CARDPUTER_MODULE_DIRS}; do
        oe_runmake -C ${STAGING_KERNEL_DIR} O=${STAGING_KERNEL_BUILDDIR} \
            M=${S}/$d ${CARDPUTER_MAKE_VARS} \
            MODLIB=${D}${nonarch_base_libdir}/modules/${KERNEL_VERSION} INSTALL_MOD_DIR=extra \
            DEPMOD=echo \
            modules_install
    done
    # Kbuild leaves these behind; the kernel recipe owns them.
    rm -f ${D}${nonarch_base_libdir}/modules/*/modules.*
}

# Downstream workaround DP-003 (docs/deviations.md): the LCD's SPI
# modalias is "spi:" + the overlay's first compatible without vendor prefix
# ("spi:st7789v_lcd"), which the driver does not declare, so the panel never
# autoloads. Raspberry Pi OS hides this with raspberrypi-sys-mods' i2cprobe.
# The alias ships in the module's own package (kernel-module-panel-mipi-dbi-m).
KERNEL_MODULE_PROBECONF += "panel-mipi-dbi-m"
module_conf_panel-mipi-dbi-m = "alias spi:st7789v_lcd panel_mipi_dbi_m"

# ${PN} is the meta-package of the split kernel-module-* packages
# (module.bbclass): installing it installs every vendor module.
