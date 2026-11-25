# Differences from upstream

Every way this layer departs from its upstreams (meta-raspberrypi, the vendor's
m5stack-linux-dtoverlays, the kernel configuration) for the board to work. Each entry gives the
root cause, the evidence, the local fix, the test that covers it and a removal condition that can
be checked against the pinned revisions. The code refers to these IDs (`DP-00n`) at each fix.
IDs are never reused.

| ID | Difference | Upstream | Remove when |
|---|---|---|---|
| DP-001 | `rpi-cmdline`: defines `CMDLINE_CMA`, referenced but undefined | meta-raspberrypi | the pinned revision defines `CMDLINE_CMA` |
| DP-002 | Kernel: in-tree `bq27xxx_battery`, `bmi270`, `bmc150_magn` disabled (vendor modules of the same name) | — (vendor drivers) | the in-tree drivers pass `hwtest` on both editions |
| DP-003 | LCD: modprobe alias, because the panel's SPI modalias matches no module | m5stack-linux-dtoverlays | the pinned vendor revision declares `st7789v_lcd` |
| DP-004 | Wi-Fi: board package with the CM0's BCM43439 firmware and NVRAM | meta-raspberrypi | the pinned revision packages the CM0 files |

## DP-001: `CMDLINE_CMA` undefined in rpi-cmdline

- **Component:** `recipes-bsp/bootfiles/rpi-cmdline.bb`, meta-raspberrypi.
- **Affected:** every branch since commit `d3cdc30` (2022-10-04, "rpi-cmdline: Leave cma value to
  kernel default", fixing upstream issue #1095), including `wrynose` (`919588393f41`, pinned).
- **Reproduce:** any rpi machine: `bitbake -e rpi-cmdline | grep ^CMDLINE=` shows a literal
  `${CMDLINE_CMA}`.
- **Root cause:** `d3cdc30` removed both `CMDLINE_CMA ?=` defaults and kept the reference in
  `CMDLINE`.
- **Expected:** no unexpanded variable in `CMDLINE`. **Actual:** literal survives into the task
  script and its signature; the file is correct only because the shell expands it to
  empty. **Verified 2026-11-17** (`bitbake -e -R` with the bbappend masked, wrynose pin): `CMDLINE`
  holds `\${CMDLINE_CMA}`; the generated `do_compile` is
  `echo "root=… rootwait ${CMDLINE_CMA} console=tty1 …" > cmdline.txt`; run under `sh` it writes
  `root=/dev/mmcblk0p2 rootfstype=ext4 rootwait  console=tty1 …` (empty expansion, double space).
  So the defect is **low impact**: the file is correct today; the literal sits in the task
  signature and would be expanded by anything named `CMDLINE_CMA` in the task environment.
- **Local fix:** `recipes-bsp/bootfiles/rpi-cmdline.bbappend` (`CMDLINE_CMA:cardputer-zero ?= ""`),
  isolated, commented.
- **Upstream fix:** define `CMDLINE_CMA ?= ""` in `rpi-cmdline.bb`, the same default as the local
  fix.
- **Test:** `tests/check-image.sh` "cmdline.txt: no unexpanded variable (DP-001)".
- **Removal:** when the pinned meta-raspberrypi `rpi-cmdline.bb` defines `CMDLINE_CMA`: delete the
  `CMDLINE_CMA` line and its comment from the bbappend, which keeps the board kernel arguments.

## DP-002: in-tree drivers disabled in favour of vendor modules

- **Component:** `recipes-kernel/linux/files/cardputer-zero.cfg` (kernel configuration fragment).
- **Why:** the vendor ships `bq27xxx_battery(_i2c)`, `bmi270_*` and `bmc150_magn*` modules with
  the same names as in-tree drivers. Two modules of the same name cannot be packaged.
- **Classification:** a configuration choice, not a defect. Open question: what do the vendor
  forks change compared to 6.18 mainline, which has BQ27220 and BMI270 support? If the in-tree
  drivers work on the hardware, the vendor copies should go, and the fragment's lines that
  disable the in-tree drivers with them.
- **Evidence:** the vendor modules pass `hwtest` on both editions (B01, H10; IMU checks M01, M02,
  H11 on the Full).
- **Test:** `hwtest` B01, H10, M01, M02, H11, run on an image built with the in-tree drivers.
- **Related, not fixed:** two vendor modules also claim *generic* compatibles that an in-tree
  module (still built, installed with `kernel-modules`) claims too: `pwm_bl_m5stack` matches
  `"pwm-backlight"` (in-tree `pwm_bl`), `panel-mipi-dbi-m` matches `"panel-mipi-dbi-spi"` (in-tree
  `panel-mipi-dbi`). The board's own overlay uses the vendor-specific strings, so the board is
  not affected; a user overlay with the generic strings would get whichever module probes
  first. Upstream candidate (m5stack-linux-dtoverlays): drop the generic entries.
- **Removal:** when the in-tree drivers pass `hwtest` on both editions: drop the vendor copies and
  the `# CONFIG_... is not set` lines for them. Keep `CONFIG_RTC_DRV_DS1307=y` in the fragment:
  it is not part of this deviation (the RTC driver is built in so that the system clock is set
  from the RTC at boot).

## DP-003: LCD panel module never autoloads (SPI modalias)

- **Component:** the vendor's LCD overlay and `panel-mipi-dbi-m` driver,
  m5stack-linux-dtoverlays (`75518549a264`, pinned).
- **Seen:** first QEMU boot of the image (2026-11-17): no `/dev/fb*`, no DRM card;
  `panel_mipi_dbi_m` not loaded; `modprobe panel-mipi-dbi-m` by hand brings the LCD up.
- **Root cause:** the overlay node has
  `compatible = "cardputerzero,st7789v_lcd", "panel-mipi-dbi-m5stack"`. The SPI core
  (`spi_uevent`, 6.18) announces `MODALIAS=spi:` + the first compatible without vendor prefix =
  `spi:st7789v_lcd`; it does not emit an `of:` modalias. The vendor driver's tables declare
  `spi:panel-mipi-dbi-m5stack` and `of:…Cpanel-mipi-dbi-m5stack`, so nothing matches.
- **Why the vendor image works:** Raspberry Pi OS ships `raspberrypi-sys-mods`
  `15-i2c-modprobe.rules` → `i2cprobe`, which retries `modprobe spi:<each compatible>`. That
  helper is Raspberry-Pi-OS-specific; Yocto, Buildroot and plain Debian do not have it.
- **Classification:** vendor defect (driver/overlay mismatch), masked by a distro helper. The
  in-tree `panel-mipi-dbi` (6.18) has the same gap: its binding puts the panel's own compatible
  first (`sainsmart18`, `saef,sftc154b`, `shineworld,lh133k`), its SPI id table lists only
  `panel-mipi-dbi-spi`, and `spi_uevent()` emits no `of:` modalias, so those panels do not
  autoload either.
- **Local fix:** `recipes-kernel/cardputer-zero-drivers/cardputer-zero-drivers_git.bb`:
  `KERNEL_MODULE_PROBECONF` / `module_conf_panel-mipi-dbi-m` =
  `alias spi:st7789v_lcd panel_mipi_dbi_m`, shipped in `kernel-module-panel-mipi-dbi-m` itself
  (`${modprobedir}/panel-mipi-dbi-m.conf`). Validated on both editions (`hwtest` D02, L01, H01).
- **Upstream fix (candidate):** add `{ "st7789v_lcd", 0 }` to the driver's `spi_device_id` table.
  The overlay's compatible order cannot change instead: the driver loads its init sequence from
  `<first compatible>.bin` (`cardputerzero,st7789v_lcd.bin`), so the panel-specific compatible
  must stay first.
- **Test:** `tests/check-image.sh` "rootfs: LCD autoload alias (DP-003)"; `tests/vm-test.sh`
  "vendor board drivers loaded", "LCD autoloaded through the modprobe alias", "LCD: DRM panel
  and /dev/fb_lcd".
- **Removal:** when the pinned vendor revision declares `st7789v_lcd` in the driver's SPI id
  table: delete the alias.

## DP-004: BCM43439 Wi-Fi does not come up (linux-firmware-rpidistro)

- **Component:** `recipes-kernel/linux-firmware-rpidistro/linux-firmware-rpidistro_git.bb`,
  meta-raspberrypi (firmware-nonfree `c9d3ae6`).
- **Seen:** first Full-board `hwtest` run (2026-11-21, check W01): no `wlan0`;
  `Direct firmware load for brcm/brcmfmac43439-sdio.bin failed with error -2`. With the firmware
  found, the chip still does not start: `brcmf_sdio_htclk: HT Avail timeout`. The CM0's radio is
  a BCM43439 (`chip BCM43439/5`).
- **Root cause:**
  1. Recipe: `linux-firmware-rpidistro-bcm43439` ships only `cypress/cyfmac43439-sdio.*`. The
     Debian tree also has `brcm/brcmfmac43439-sdio.*` symlinks to them, but the recipe's `brcm/`
     copy loop lists the other chips only, and brcmfmac (6.18) loads the `brcm/` names.
  2. NVRAM: at `c9d3ae6`, `cyfmac43439-sdio.txt` sets `boardflags3=0x08000000`, which tells the
     chip to use an external low-power oscillator. The CM0 has none, so the chip's clock never
     starts. firmware-nonfree `7edd4f5` (2025-09-25, "Add support for CM0s with CYW43439":
     "update the .txt file to not require an external oscillator") changes only that value, to
     `0x04000000`, and adds the CM0-specific names
     `brcm/brcmfmac43439-sdio.raspberrypi,0-compute-module.{bin,clm_blob,txt}`, which brcmfmac
     tries before the generic ones. The `.bin` and `.clm_blob` are unchanged (same sha256).
- **Local fix:** `recipes-kernel/cardputer-zero-wifi-firmware` installs the three CM0-specific
  files from `7edd4f5` (same license as the upstream package, `Synaptics-rpidistro`).
  `conf/machine/cardputer-zero.conf` recommends it and `bluez-firmware-rpidistro-bcm4343a2-hcd`
  instead of the other chips' firmware, for images with `packagegroup-base`
  (`MACHINE_EXTRA_RRECOMMENDS`), as for the other Raspberry Pi machines. The shared
  `linux-firmware-rpidistro` recipe is not modified, so other machines are not affected.
  Validated on both editions (`hwtest` W01, W02).
- **Upstream fix (candidate):** move `SRCREV` to firmware-nonfree `7edd4f5` or later and package
  the 43439 `brcm/` names (generic and CM0-specific) in `${PN}-bcm43439`.
- **Test:** `hwtest` W01/W02 on the board.
- **Removal:** when the pinned meta-raspberrypi packages a firmware revision with the CM0 files:
  delete the board package; the machine then recommends `linux-firmware-rpidistro-bcm43439`.
