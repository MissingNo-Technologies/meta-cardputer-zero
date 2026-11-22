#!/usr/bin/env bash
# Static checks for the layer that need no build: pins, licenses, secrets,
# shell scripts, distribution neutrality, boot configuration. TAP output.
# shellcheck disable=SC2001,SC2016,SC2317  # functions run via t(); single-quoted sh -c bodies
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1
n=0; fail=0
t() { local d="$1"; shift; n=$((n+1)); local o; if o=$("$@" 2>&1); then echo "ok $n - $d"; else echo "not ok $n - $d"; sed 's/^/#   /' <<<"$o" | head -8; fail=$((fail+1)); fi; }
LAYER="conf recipes-bsp recipes-core recipes-kernel"
M=conf/machine/cardputer-zero.conf

pins() {  # every kas repo with a url has a 40-hex commit
  for f in kas/cardputer-zero.yml kas/check-layer.yml; do
    python3 -I - "$f" <<'PY' || return 1
import re, sys
txt = open(sys.argv[1]).read()
blocks = re.split(r"\n  (?=[a-z][\w-]*:\n)", txt.split("repos:", 1)[1].split("local_conf_header:")[0])
bad = [b.split(":")[0].strip() for b in blocks if "url:" in b and not re.search(r"commit: [0-9a-f]{40}\b", b)]
if bad: print(sys.argv[1], "unpinned:", bad); sys.exit(1)
PY
  done
}
t "kas: every external repository pinned to a commit" pins
t "ci: every action pinned to a commit" sh -c "! grep -rhE '^\s*-?\s*uses:' .github/workflows | grep -vE 'uses: [^@]+@[0-9a-f]{40}( |$)'"
t "kas: container pinned by digest" grep -q 'KAS_CONTAINER_IMAGE=.*@sha256:[0-9a-f]\{64\}' scripts/kas
license() {  # every recipe declares LICENSE, in itself or in a .inc it requires
  local f inc
  # shellcheck disable=SC2086  # $LAYER is a list of directories
  while IFS= read -r f; do
    grep -q '^LICENSE\b' "$f" && continue
    inc=$(sed -n 's/^require \(.*\.inc\)$/\1/p' "$f")
    [ -f "$(dirname "$f")/$inc" ] && inc="$(dirname "$f")/$inc"
    [ -n "$inc" ] && grep -q '^LICENSE\b' "$inc" && continue
    echo "$f"; return 1
  done < <(find $LAYER -name '*.bb')
}
t "recipes: every .bb declares LICENSE" license
t "recipes: git SRC_URIs have a SRCREV" sh -c "for f in \$(grep -rl 'git://' $LAYER); do grep -q 'SRCREV *= *\"[0-9a-f]\{40\}\"' \"\$f\" || { echo \"\$f\"; exit 1; }; done"
t "no secret-like content" sh -c '! grep -rIlE "BEGIN [A-Z ]*PRIVATE KEY|tskey-[a-z]+-|psk=[^$]" --exclude-dir=build --exclude-dir=.git --exclude-dir=tests .'
t "no default passwords configured" sh -c "! grep -rnE 'debug-tweaks|empty-root-password|allow-empty-password|usermod -p .[^\$]' $LAYER kas --exclude-dir=local --include=*.bb --include=*.conf --include=*.yml --include=*.bbappend | grep -vE ':[0-9]+:\s*#|:remove'"
t "patches: every .patch has Upstream-Status" sh -c "for p in \$(find $LAYER -name '*.patch'); do grep -q '^Upstream-Status:' \"\$p\" || { echo \"\$p\"; exit 1; }; done"
t "shellcheck" shellcheck scripts/kas tests/*.sh recipes-bsp/cardputer-zero-hwtest/files/hwtest.sh

boot() {  # config.txt lines the board needs (parity with the vendor image)
  for l in "dtparam=i2s=on" "dtparam=audio=off" "camera_auto_detect=0" "display_auto_detect=1" \
           "max_framebuffers=2" "disable_fw_kms_setup=1" "arm_64bit=1" "arm_boost=1" "dtoverlay=dwc2" \
           "dtoverlay=cardputerzero-v5-overlay" "dtoverlay=bq27220_v5" \
           "dtoverlay=gpio-ir,gpio_pin=13,gpio_pull=up" "dtoverlay=gpio-ir-tx,gpio_pin=12"; do
    grep -qF "$l" "$M" || { echo "missing: $l"; return 1; }
  done
  grep -q '^VC4DTBO ?= "vc4-kms-v3d,cma-64"' "$M" && grep -q '^GPU_MEM ?= "128"' "$M" && grep -q '^ENABLE_UART ?= "1"' "$M"
}
t "config.txt: board configuration complete (machine conf)" boot
weak() {  # user-tunable knobs are weak defaults set before the include (local.conf is parsed first)
  local inc; inc=$(grep -n '^include conf/machine/include/rpi-base.inc' "$M" | cut -d: -f1)
  for v in VC4DTBO GPU_MEM ENABLE_UART DISABLE_OVERSCAN ENABLE_I2C ENABLE_SPI_BUS CMDLINE_SERIAL \
           SERIAL_CONSOLES CMDLINE_IFNAMES CMDLINE_DWC_OTG CARDPUTER_CMDLINE IMAGE_FSTYPES; do
    l=$(grep -nE "^$v \?=" "$M" | cut -d: -f1)
    if [ -z "$l" ] || [ "$l" -ge "$inc" ]; then echo "$v: not a ?= default before the include"; return 1; fi
  done
  ! grep -nE '^(CMDLINE_DEBUG|RPI_EXTRA_CONFIG|IMAGE_FSTYPES|SERIAL_CONSOLES|WKS_FILE) *=' "$M"
}
t "machine conf: knobs are overridable from local.conf" weak
t "distribution-neutral: no distro configuration in the layer" sh -c "[ ! -d conf/distro ] && ! grep -rnE '^(DISTRO|DISTRO_FEATURES|INIT_MANAGER) *[?:+]*=' $LAYER"
t "cmdline: no serial console (UART belongs to the expansion module)" grep -q '^CMDLINE_SERIAL ?= ""' "$M"
t "kas: test-only access stays out of kas/" sh -c "! grep -rlE 'empty-root-password|allow-empty-password' --exclude-dir=local kas"
t "check-commits: an invalid range fails, an empty one passes" sh -c \
  "! tests/check-commits.sh no-such-ref-for-check-static >/dev/null 2>&1 && tests/check-commits.sh HEAD..HEAD >/dev/null"
echo "1..$n"
exit $(( fail > 0 ))
