SUMMARY = "Minimal Cardputer Zero hardware image"
DESCRIPTION = "Boots the board with all board drivers, overlays and basic \
hardware tools, to validate the BSP on its own. No user accounts and no remote \
access are configured: root is locked. Add your own access (SSH keys, users) in \
your distro or image; never a default password."
LICENSE = "MIT"

inherit core-image

IMAGE_INSTALL = " \
    packagegroup-core-boot \
    kernel-modules \
    cardputer-zero-drivers \
    cardputer-zero-firmware \
    cardputer-zero-udev-rules \
    cardputer-zero-keymap \
    kbd \
    i2c-tools \
    alsa-utils \
    ${CORE_IMAGE_EXTRA_INSTALL} \
"
IMAGE_LINGUAS = ""
