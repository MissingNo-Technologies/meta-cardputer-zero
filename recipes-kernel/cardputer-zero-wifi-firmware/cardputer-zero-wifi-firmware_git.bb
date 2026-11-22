SUMMARY = "BCM43439 Wi-Fi firmware and NVRAM for the Raspberry Pi CM0"
DESCRIPTION = "The CM0-specific firmware names brcmfmac loads first \
(brcm/brcmfmac43439-sdio.raspberrypi,0-compute-module.*), from firmware-nonfree \
7edd4f5, whose NVRAM does not require an external low-power oscillator. \
See DP-004 in docs/deviations.md."
HOMEPAGE = "https://github.com/RPi-Distro/firmware-nonfree"
SECTION = "kernel"

# Same files and license as linux-firmware-rpidistro-bcm43439 (meta-raspberrypi).
LICENSE = "Synaptics-rpidistro"
LIC_FILES_CHKSUM = "file://debian/copyright;md5=454e44c688dc909e16223e4aee63568c"
NO_GENERIC_LICENSE[Synaptics-rpidistro] = "debian/copyright"
LICENSE_FLAGS = "synaptics-killswitch"

# DP-004: meta-raspberrypi (wrynose and master) pins firmware-nonfree c9d3ae6,
# whose cyfmac43439-sdio.txt sets boardflags3=0x08000000 (external low-power
# oscillator). The CM0 has none: the chip's clock never starts ("brcmf_sdio_htclk:
# HT Avail timeout"). 7edd4f5 ("Add support for CM0s with CYW43439") changes that
# value only and adds the CM0-specific names installed here. The .bin and
# .clm_blob are the same as at c9d3ae6. Remove when meta-raspberrypi packages
# a firmware-nonfree revision with the CM0 files.
SRC_URI = "git://github.com/RPi-Distro/firmware-nonfree;branch=bookworm;protocol=https"
SRCREV = "7edd4f5f39e611b9d9969e6e78460ffde8ad7847"
PV = "20250925+git"

COMPATIBLE_MACHINE = "cardputer-zero"
PACKAGE_ARCH = "${MACHINE_ARCH}"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

do_install() {
    install -d ${D}${nonarch_base_libdir}/firmware/brcm
    for ext in bin clm_blob txt; do
        install -m 0644 ${S}/debian/config/brcm80211/cypress/cyfmac43439-sdio.${ext} \
            "${D}${nonarch_base_libdir}/firmware/brcm/brcmfmac43439-sdio.raspberrypi,0-compute-module.${ext}"
    done
    install -m 0644 ${S}/debian/copyright \
        ${D}${nonarch_base_libdir}/firmware/copyright.cardputer-zero-wifi-firmware
}

FILES:${PN} = "${nonarch_base_libdir}/firmware"
# brcmfmac module options of the Raspberry Pi firmware packages (roaming off).
RDEPENDS:${PN} = "linux-firmware-rpidistro-module-conf"
