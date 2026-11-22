#!/usr/bin/env bash
# Copy hardware test reports (hwtest on the board) from the SD card's boot
# partition into the repository.
#
#   tests/hw-collect.sh /media/$USER/boot     mounted boot partition
#   tests/hw-collect.sh /dev/sdX1             unmounted partition (read with mtools; may need sudo)
#
# Every run in hwtest/ on the card goes to build/hw-results/<date>-<time>-<edition>-<board>/
# (everything, including the device-tree dump), and the shareable part (report
# and text logs, identifiers already redacted on the board) to
# docs/hardware/results/<date>-<time>-<edition>-<board>/ (ignored by git), with a notes.md for the
# observations hwtest cannot make (boot, power-off, anything seen). Runs
# already collected are skipped. Prints each new report.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:?usage: tests/hw-collect.sh BOOT_MOUNT_OR_PARTITION}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
if [[ -b "$SRC" || -f "$SRC" ]]; then
  MTOOLS_SKIP_CHECK=1 mcopy -s -n -i "$SRC" ::hwtest "$tmp/" || { echo "no hwtest/ on $SRC" >&2; exit 1; }
  CARD="$tmp/hwtest"
else
  CARD="$SRC/hwtest"
fi
[[ -d "$CARD" ]] || { echo "no hwtest/ in $SRC: was hwtest run on the board?" >&2; exit 1; }

new=0
for run in "$CARD"/run*; do
  [[ -f "$run/report.md" ]] || continue
  board=$(sed -n 's/^| Board id[^|]*| \([^ |]*\) |.*/\1/p' "$run/report.md")
  # A re-flashed card numbers its runs from run01 again: identify a run by its report.
  id=$(sha256sum "$run/report.md" | cut -c1-16)
  if grep -qsx -- "$id" "$ROOT/build/hw-results/.collected"; then continue; fi
  # Named by the run's start time (UTC, from the board's clock), edition and board:
  # run numbers restart on every flashed card.
  start=$(sed -n 's/^| System time at start[^|]*| \([0-9-]*\) \([0-9]*\):\([0-9]*\).*/\1-\2\3/p' "$run/report.md")
  edition=$(sed -n 's/^| Edition[^|]*| \([^ |]*\) |.*/\1/p' "$run/report.md")
  name="${start:-$(date +%F)}-${edition:-unknown}-${board:-unknown}"
  i=2; base="$name"; while [[ -e "$ROOT/docs/hardware/results/$name" ]]; do name="$base-$i"; i=$((i + 1)); done
  raw="$ROOT/build/hw-results/$name"; doc="$ROOT/docs/hardware/results/$name"
  mkdir -p "$raw" "$doc/logs"
  cp -r "$run/." "$raw/"
  cp "$run/report.md" "$doc/"
  find "$run/logs" -maxdepth 1 -name '*.txt' -exec cp {} "$doc/logs/" \;
  cat > "$doc/notes.md" <<NOTES
# Tester notes: $name ($(basename "$run") on the card)

Observations hwtest cannot make. Edit, then commit with the report.

- Image: \`scripts/kas build ...\` (kas files used):
- SD card (brand, size):
- Power: USB supply / battery only:
- Power-on to kernel text on the LCD (s):
- Power-on to login prompt (s):
- Anything odd during boot (flicker, garbage, resets):
- \`poweroff\`: LCD off and board powered down? (y/n, details):
- \`reboot\`: comes back? (y/n):
- Other:
NOTES
  echo "$id" >> "$ROOT/build/hw-results/.collected"
  echo "==> $doc"
  cat "$doc/report.md"
  new=$((new + 1))
done
# Run with sudo (to read the partition): give the files to the invoking user.
if [[ -n "${SUDO_UID:-}" ]]; then
  chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$ROOT/docs/hardware" "$ROOT/build/hw-results"
fi
echo "$new new run(s) collected"
