# Differences from upstream

Every way this layer departs from its upstreams (meta-raspberrypi, the vendor's
m5stack-linux-dtoverlays, the kernel configuration) for the board to work. Each entry gives the
root cause, the evidence, the local fix, the test that covers it and a removal condition that can
be checked against the pinned revisions. The code refers to these IDs (`DP-00n`) at each fix.
IDs are never reused.

| ID | Difference | Upstream | Remove when |
|---|---|---|---|
| DP-001 | `rpi-cmdline`: defines `CMDLINE_CMA`, referenced but undefined | meta-raspberrypi | the pinned revision defines `CMDLINE_CMA` |
| DP-002 | Kernel: in-tree `bq27xxx_battery`, `bmi270`, `bmc150_magn` disabled (vendor modules of the same name) | — (vendor drivers) | the in-tree drivers work on both editions |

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
- **Removal:** when the pinned meta-raspberrypi `rpi-cmdline.bb` defines `CMDLINE_CMA`: delete the
  `CMDLINE_CMA` line and its comment from the bbappend, which keeps the board kernel arguments.

## DP-002: in-tree drivers disabled in favour of vendor modules

- **Component:** `recipes-kernel/linux/files/cardputer-zero.cfg` (kernel configuration fragment).
- **Why:** the vendor ships `bq27xxx_battery(_i2c)`, `bmi270_*` and `bmc150_magn*` modules with
  the same names as in-tree drivers. Two modules of the same name cannot be packaged.
- **Classification:** a configuration choice, not a defect. Open question: what do the vendor
  forks change compared to 6.18 mainline, which has BQ27220 and BMI270 support? If the in-tree
  drivers work on the hardware, the vendor copies should go, and this fragment with them.
- **Related, not fixed:** two vendor modules also claim *generic* compatibles that an in-tree
  module (still built, installed with `kernel-modules`) claims too: `pwm_bl_m5stack` matches
  `"pwm-backlight"` (in-tree `pwm_bl`), `panel-mipi-dbi-m` matches `"panel-mipi-dbi-spi"` (in-tree
  `panel-mipi-dbi`). The board's own overlay uses the vendor-specific strings, so the board is
  not affected; a user overlay with the generic strings would get whichever module probes
  first. Upstream candidate (m5stack-linux-dtoverlays): drop the generic entries.
- **Removal:** when the in-tree drivers work on both editions: drop the vendor copies and
  the fragment.
