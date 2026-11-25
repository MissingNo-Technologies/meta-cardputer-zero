# meta-cardputer-zero

[![CI](https://github.com/MissingNo-Technologies/meta-cardputer-zero/actions/workflows/ci.yml/badge.svg?branch=wrynose)](https://github.com/MissingNo-Technologies/meta-cardputer-zero/actions/workflows/ci.yml)

Yocto/OpenEmbedded board support for the **M5Stack Cardputer Zero** (Raspberry Pi CM0 /
BCM2710A1, 64-bit). Distribution-neutral: no distribution or product policy in this layer.

## Status

Built with Yocto 6.0 "Wrynose". One image runs on both editions. **Validated on a Cardputer Zero
(Full) and a Zero-Lite** with the on-board test tool, `hwtest` (2026-11-25): LCD and backlight,
keyboard (including the Sym layer), speaker, headphones and microphone, fuel gauge and charging,
RTC (kept across power-off), IR receiver and transmitter, Wi-Fi, Bluetooth, Ethernet, USB-A and
USB-C; on the Full, also the IMU, magnetometer and camera (test pattern and live picture). The
automated checks also boot the image on an emulated board (QEMU). See
[Testing on hardware](#testing-on-hardware).

## Dependencies

| Layer | URI | Branch | Notes |
|---|---|---|---|
| openembedded-core (`meta`) | https://git.openembedded.org/openembedded-core | wrynose | |
| meta-raspberrypi | https://git.yoctoproject.org/meta-raspberrypi | wrynose | common Raspberry Pi settings (`rpi-base.inc`), kernel `linux-raspberrypi` 6.18 |

The revisions the layer is built and tested with are pinned in
[kas/cardputer-zero.yml](kas/cardputer-zero.yml).

## Machine and configuration

- `MACHINE = "cardputer-zero"`: one machine and one image for both shipping editions. At boot,
  `cardputer-zero-edition` detects the Full (its BMI270 IMU) and applies the camera and IMU
  overlays at runtime; the Lite never describes them, so nothing probes for missing hardware.
- `CARDPUTER_CMDLINE` (default `console=tty1`): board kernel arguments, appended to
  meta-raspberrypi's `CMDLINE`. The default keeps the kernel log and a login on the LCD. A
  product with a splash screen typically sets `console=tty1 quiet fbcon=map:off` and installs
  `cardputer-zero-splash`.
- `CARDPUTER_WIFI_REGDOM`: optional ISO 3166 alpha-2 code (`cfg80211.ieee80211_regdom=`).
- No serial console and no serial getty by default: the UART on the expansion port belongs to the
  attached module (for example a GNSS receiver). On a bench board, set
  `CMDLINE_SERIAL = "console=serial0,115200"` and `SERIAL_CONSOLES = "115200;ttyS0"`.
- The `config.txt` and image settings (`GPU_MEM`, `VC4DTBO`, `ENABLE_*`, `IMAGE_FSTYPES`, the
  `CMDLINE_*` variables) are weak defaults: `local.conf` and the distro can override them, as
  documented by meta-raspberrypi. Lines added with `RPI_EXTRA_CONFIG` come after the board's
  lines in `config.txt`, so they take precedence.
- U-Boot is optional (`RPI_USE_U_BOOT = "1"`, see [kas/u-boot.yml](kas/u-boot.yml)); by default
  the firmware loads the kernel directly, as on the vendor image. The U-Boot path is not
  validated on hardware.

Minimal image: `bitbake cardputer-zero-minimal-image` (board drivers, `kbd`, `i2c-tools`,
`alsa-utils`). It configures no user access: root is locked. The image does not choose the init
system; the supplied kas configuration selects systemd (`INIT_MANAGER = "systemd"`), and systemd
is the only init system the layer has been tested with.

## Build

Requirements: Docker and roughly 100 GB of disk. kas runs in a container pinned by digest;
every layer is pinned to a commit in [kas/cardputer-zero.yml](kas/cardputer-zero.yml).

```bash
scripts/kas build kas/cardputer-zero.yml                # Cardputer Zero and Zero-Lite
scripts/kas shell kas/cardputer-zero.yml                # bitbake shell
```

Images land in `build/build/tmp/deploy/images/cardputer-zero/`. Downloads and sstate live in
`../yocto-cache` (set `YOCTO_CACHE` to share an existing cache).

To use the layer in your own build, add it next to `meta-raspberrypi`, set
`MACHINE = "cardputer-zero"`, and accept the Wi-Fi firmware's license (Synaptics, the same flag
meta-raspberrypi's `linux-firmware-rpidistro` needs):

```
LICENSE_FLAGS_ACCEPTED += "synaptics-killswitch"
```

Without it, `cardputer-zero-wifi-firmware` is skipped and images with `packagegroup-base` fail
with "Nothing RPROVIDES 'cardputer-zero-wifi-firmware'". The kas configuration sets it.

## Tests

```bash
tests/check-static.sh                                   # metadata checks, no build
tests/check-image.sh                                    # built image: boot partition and rootfs
PROFILE=bench tests/check-image.sh                      # after a hwtest bench build (tests/kas/hw.yml)
tests/check-layer.sh                                    # yocto-check-layer (Yocto Project Compatible)
tests/check-commits.sh origin/wrynose..HEAD             # your commits: Signed-off-by, subject length
```

CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs `check-static.sh` and
`check-layer.sh` on every push and pull request to `wrynose`, and `check-commits.sh` on pull
requests. It also builds the image and the hwtest bench image and checks both with
`check-image.sh`, starting from the sstate cache of earlier runs
([tests/ci-build.sh](tests/ci-build.sh)): a change that leaves most recipes alone builds in
minutes. The bench image of each run can be downloaded from its page for 7 days, to flash for a
hardware test. The emulator and hardware tests run locally.

[tests/vm-test.sh](tests/vm-test.sh) boots the image (built with
[tests/kas/vm.yml](tests/kas/vm.yml), which adds passwordless root SSH for the test only) on an
emulated board. The emulator (a QEMU `cardputer-zero` machine with firmware emulation) is a
separate project and not part of this layer.

### Testing on hardware

`hwtest` (package `cardputer-zero-hwtest`) checks the board support on the board itself and writes
a report to the SD card's boot partition. No image of this layer installs it. Build a bench image
with [tests/kas/hw.yml](tests/kas/hw.yml):

```bash
scripts/kas build kas/cardputer-zero.yml:tests/kas/hw.yml
```

In your own build, the same in `local.conf` (bench only: root logs in without a password):

```
EXTRA_IMAGE_FEATURES += "empty-root-password"
CORE_IMAGE_EXTRA_INSTALL += "cardputer-zero-hwtest packagegroup-base iw bluez5"
INHERIT += "image-buildinfo"
```

`cardputer-zero-hwtest` is the test tool. `packagegroup-base` brings what a distribution would add
for the radios (Wi-Fi and Bluetooth firmware, through `MACHINE_EXTRA_RRECOMMENDS`). `iw` and
`bluez5` are for the Wi-Fi and Bluetooth checks, which are skipped without them.
`image-buildinfo` records the layer revisions in the report.

Flash the card (check the device with `lsblk`: this overwrites it), boot the board, log in as
`root` on the LCD console, and run the test:

```bash
sudo bmaptool copy build/build/tmp/deploy/images/cardputer-zero/cardputer-zero-minimal-image-cardputer-zero.rootfs.wic.bz2 /dev/sdX
```

```
hwtest              # automatic checks, then guided ones: answer y (works), n (fails), s (skip)
hwtest --auto       # automatic checks only
hwtest failed       # rerun what failed in the latest report on the card
hwtest w c03 h13    # only the checks whose IDs start with these
```

Without a usable console, append `cardputer.hwtest=auto` to `cmdline.txt` on the boot partition:
the automatic checks then run at boot. Read the reports on a PC with
`tests/hw-collect.sh /media/$USER/boot`. The full procedure, the list of checks and the latest
results: [docs/hardware-testing.md](docs/hardware-testing.md).

## What the layer provides

- `cardputer-zero-drivers`: the vendor out-of-tree kernel modules (LCD panel and backlight,
  TCA8418 keyboard, ES8389 codec and sound card, BQ27220 fuel gauge, M5IOE1 I/O expander,
  power-fail handler, SPI chip-select forwarder, BMI270/BMM150 IMU), built from
  [m5stack-linux-dtoverlays](https://github.com/m5stack/m5stack-linux-dtoverlays) at a pinned
  revision.
- `cardputer-zero-overlays`: the vendor device-tree overlays, deployed to the boot partition (no
  package).
- `cardputer-zero-firmware`: the LCD init sequence and the BMI270 IMU configuration blob.
- `cardputer-zero-udev-rules`: the vendor udev rules and tmpfiles (LCD, keyboard, LEDs) and the
  systemd-backlight mask.
- `cardputer-zero-keymap` (recommended): the console keymap for the keyboard's Sym layer, loaded at
  boot; without it the keyboard types no symbol on the console (Sym+R acts as Home).
- `cardputer-zero-splash` (optional): the vendor's `fb_load` splash service.
- `cardputer-zero-edition`: a boot service that detects the edition. The Full's BMI270 IMU answers
  on i2c-1 at 0x68; on the Full it applies the camera (IMX219) and IMU (BMI270/BMM150) overlays
  with `dtoverlay` (from meta-raspberrypi's `raspi-utils`), and their drivers load. It assumes the
  camera comes with the IMU, as on both shipping editions. The result is in
  `/run/cardputer-zero/edition`.
- `cardputer-zero-wifi-firmware`: the CM0's BCM43439 Wi-Fi firmware and NVRAM (DP-004),
  recommended by the machine like the other radio firmware (images with `packagegroup-base`).
- `linux-raspberrypi` append: disables in-tree drivers that collide with vendor module names;
  builds the RTC driver (Epson RX8130) in, so the system clock is set from the RTC at boot.
- `rpi-cmdline` append: board kernel arguments.
- `u-boot` append: no autoboot key check and no USB in U-Boot (only with `RPI_USE_U_BOOT`).

## Expansion port and Grove

The expansion port takes M5Stack's Caps. Their radios have no kernel drivers: applications drive
them from userspace, as M5Stack's own Cap applications do. The layer provides what they use:

| Cap | Chips | Interfaces |
|---|---|---|
| Cap CC1101 | CC1101 (sub-GHz), ST25R3916 (NFC) | CC1101 on `/dev/spidev0.1`; ST25R3916 on `/dev/spidev0.2` (chip select 2 on GPIO22, `spi0-spidev2-gpio22-overlay`, applied on demand); GPIO26 power enable, GPIO23 NFC interrupt |
| Cap LoRa-1262 | SX1262 (LoRa), GNSS receiver, PI4IOE5V6408 I/O expander | SX1262 on `/dev/spidev0.1`, GPIO26 reset, GPIO22 BUSY, GPIO23 DIO1; GNSS on `/dev/ttyS0` (115200 baud); expander on i2c-1 at 0x43 |

- The Caps' 5 V supply is the `ext_5v_out` LED-class switch (`/sys/class/leds/ext_5v_out`), and
  the Grove port's is `grove_5v_out`; both are off at boot. The `gpio` group may write them.
- `spi0-spidev2-gpio22-overlay` is on the boot partition but not in `config.txt`: GPIO22 is the
  CC1101 Cap's NFC chip select and the LoRa Cap's BUSY input, so it is applied only when the NFC
  reader is used (`dtoverlay -d <boot>/overlays spi0-spidev2-gpio22-overlay`).
- No console or login uses `ttyS0`, which belongs to the attached module.
- Fit or remove a Cap only with the board powered off.
- `hwtest` identifies the chips of either Cap (checks X01 to X05).

The Grove port (HY2.0-4P) is switchable between I2C and UART according to M5Stack; `grove_fun`
(GPIO4) is the vendor's switch for it. Its wiring is not yet characterised on this layer.

Applications, `gpsd` or Meshtastic, device permissions for unprivileged users and radio region
settings are distribution or product choices, outside this layer.

## Differences from upstream

Each is documented with its root cause, test and removal condition in
[docs/deviations.md](docs/deviations.md):

- DP-001 `rpi-cmdline`: defines `CMDLINE_CMA` (undefined upstream; cosmetic).
- DP-003 LCD autoload: `alias spi:st7789v_lcd panel_mipi_dbi_m`, because the LCD's SPI modalias
  matches no module outside Raspberry Pi OS.
- DP-004 Wi-Fi firmware: meta-raspberrypi's BCM43439 NVRAM predates the CM0 (it requires an
  external oscillator the CM0 does not have) and its package lacks the names brcmfmac loads;
  `cardputer-zero-wifi-firmware` ships the CM0 files of a newer firmware-nonfree revision.
- DP-002 kernel config fragment: in-tree `bq27xxx_battery`, `bmi270`, `bmc150_magn` disabled.

## Licensing

Layer metadata (recipes, configuration, scripts, documentation): [MIT](LICENSE),
Copyright (c) 2026 MissingNo Technologies. `scripts/kas-container` is the upstream kas
script (MIT, Siemens AG). Built components keep their own licenses (vendor drivers
GPL-2.0-only; Raspberry Pi firmware under its redistributable binary license).

## Maintainer and patches

Maintainer: Khalifa Rouis <khalifa@missingno.tech>, MissingNo Technologies.

Patches: pull requests on GitHub against the `wrynose` branch, or `git format-patch` patches
sent to the maintainer. Every commit needs a `Signed-off-by` line (Developer Certificate of
Origin; `git commit -s`), and every patch file the layer carries needs an `Upstream-Status` tag.
`tests/check-commits.sh` checks your commits as CI does.

Security issues: see [SECURITY.md](SECURITY.md).
