SUMMARY = "M5Stack Cardputer Zero device-tree overlays"
DESCRIPTION = "The vendor's overlays for the board, the fuel gauge and the IMU, \
deployed for the boot partition (IMAGE_BOOT_FILES). No package."

require cardputer-zero-src.inc

inherit deploy nopackages

DEPENDS += "dtc-native"

# Overlays: <source dir>/<name>, preprocessed exactly like the vendor
# Makefiles (cpp -nostdinc -undef -x assembler-with-cpp, v0.5 hardware).
CARDPUTER_OVERLAYS = " \
    modules/CardputerZero/cardputerzero-v5-overlay \
    modules/CardputerZero/spi0-spidev2-gpio22-overlay \
    modules/CardputerZero/camera-py12-high-overlay \
    modules/CardputerZero/mic-pyg4-high-overlay \
    modules/bq27220-1.0/bq27220_v5 \
    modules/imu-1.0/bmi270_bmm150_overlay \
"

do_compile() {
    mkdir -p ${B}/overlays
    for o in ${CARDPUTER_OVERLAYS}; do
        n=$(basename $o)
        ${BUILD_CPP} -nostdinc -undef -x assembler-with-cpp -DCONFIG_CARDPUTERO_V0_5=1 \
            ${S}/$o.dts -o ${B}/$n.dts.tmp
        dtc -@ -I dts -O dtb -o ${B}/overlays/$n.dtbo ${B}/$n.dts.tmp
    done
}

do_deploy() {
    install -d ${DEPLOYDIR}/cardputer-zero-overlays
    install -m 0644 ${B}/overlays/*.dtbo ${DEPLOYDIR}/cardputer-zero-overlays/
}
addtask deploy after do_compile before do_build
