# Differences from upstream

Every way this layer departs from its upstreams (meta-raspberrypi, the vendor's
m5stack-linux-dtoverlays, the kernel configuration) for the board to work. Each entry gives the
root cause, the evidence, the local fix, the test that covers it and a removal condition that can
be checked against the pinned revisions. The code refers to these IDs (`DP-00n`) at each fix.
IDs are never reused.

| ID | Difference | Upstream | Remove when |
|---|---|---|---|
| DP-002 | Kernel: in-tree `bq27xxx_battery`, `bmi270`, `bmc150_magn` disabled (vendor modules of the same name) | — (vendor drivers) | the in-tree drivers work on both editions |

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
