#!/usr/bin/env bash
# yocto-check-layer (Yocto Project Compatible checks) on a clean export of the
# layer: the working tree also holds build/ (checked-out layers, TMPDIR), which
# the tool would scan as part of the layer. Exports the tracked and untracked,
# non-ignored files, so uncommitted changes are checked too.
#
#   tests/check-layer.sh
#   MACHINES="cardputer-zero raspberrypi0-2w-64" tests/check-layer.sh
# (meta-raspberrypi is a dependency only: it cannot pass with MACHINE=cardputer-zero alone.)
# With one machine, test_machine_signatures has nothing to compare. A second
# machine of the same tune checks that the layer leaves shared tasks alone; with
# raspberrypi0-2w-64 it needs a meta-raspberrypi where python3-adafruit-pureio's
# do_install_ptest does not depend on the machine setting ENABLE_I2C (fix:
# do_install_ptest[vardepsexclude] += "ENABLE_I2C").
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXPORT="$ROOT/build/check-layer/meta-cardputer-zero"   # /work/check-layer/... in the kas container
rm -rf "$EXPORT"; mkdir -p "$EXPORT"
# (files deleted in the working tree but still in the index are skipped)
cd "$ROOT"
git ls-files -z --cached --others --exclude-standard \
  | while IFS= read -r -d '' f; do [ -e "$f" ] && printf '%s\0' "$f"; done \
  | xargs -0 cp --parents -t "$EXPORT" --
exec "$ROOT/scripts/kas" shell kas/check-layer.yml -c \
  "yocto-check-layer --no-auto-dependency --machines ${MACHINES:-cardputer-zero} --dependency /work/meta-raspberrypi -- /work/check-layer/meta-cardputer-zero"
