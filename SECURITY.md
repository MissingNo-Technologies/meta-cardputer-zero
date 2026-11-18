# Security policy

## Scope

This layer builds board support: vendor kernel modules, device-tree overlays, firmware data
files and boot configuration for the M5Stack Cardputer Zero. Vulnerabilities in components it
only pins (Linux kernel, Raspberry Pi firmware, OpenEmbedded-Core, meta-raspberrypi) should be
reported to those projects; we track and update the pins.

## Reporting

Report suspected vulnerabilities privately, not in public issues: use GitHub's "Report a
vulnerability" (Security tab of this repository) or email khalifa@missingno.tech.

Please include the layer revision, the affected recipe or file, and how to reproduce.

## Known limitations

- The boot ROM and VideoCore firmware run first and are not verified by anything this layer
  can control; there is no hardware root of trust on this platform.
- The vendor kernel modules and the vendor `fb_load` splash loader (optional package
  `cardputer-zero-splash`, runs as root) are built unmodified from upstream sources pinned
  by commit; they have not been security-reviewed by this layer.
