#!/usr/bin/env bash
# Image builds in CI, with the sstate cache of earlier runs.
#
#   tests/ci-build.sh build KAS_CONFIG MINUTES   build, stopped after MINUTES
#   tests/ci-build.sh keep NAME                  copy the image (.wic.bz2, .bmap) to images/NAME
#   tests/ci-build.sh save [prune]               add this run's sstate to the cache for the next
#                                                run; prune: keep only what this run used (after
#                                                a successful run)
#
# Env: CI_CACHE (default ../ci-cache next to this repository):
#   mirror/      the restored cache, mounted read only as an sstate mirror
#   build-cache/ this run's downloads and sstate (objects found in the mirror
#                are symlinks to it)
#   images/      the kept images
#
# The hash-equivalence database (hashserv.db, in the sstate directory) travels
# with the objects: objects are stored under equivalent hashes, and without
# the database a build looks them up under other names and rebuilds from
# scratch, the kernel included.
#
# A build that hits MINUTES is interrupted and what it built is kept: a first
# run on an empty cache (several hours on a hosted runner) is finished by the
# next one.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CI_CACHE="${CI_CACHE:-$(dirname "$ROOT")/ci-cache}"
MIRROR="$CI_CACHE/mirror"
SSTATE="$CI_CACHE/build-cache/sstate-cache"
DEPLOY="$ROOT/build/build/tmp/deploy/images/cardputer-zero"
IMG=cardputer-zero-minimal-image-cardputer-zero.rootfs
mkdir -p "$MIRROR" "$SSTATE" "$CI_CACHE/build-cache/downloads"

case "${1:-}" in
build)
    cfg="$2"; minutes="$3"
    if [[ -f "$MIRROR/hashserv.db" && ! -f "$SSTATE/hashserv.db" ]]; then
        cp "$MIRROR"/hashserv.db* "$SSTATE/"
    fi
    echo "cache: $(find "$MIRROR" -name 'sstate:*' | wc -l) objects, $(du -sh "$MIRROR" | cut -f1)"
    export YOCTO_CACHE="$CI_CACHE/build-cache"
    # Clones from GitHub are sometimes reset: fetch the layers first, with retries.
    for try in 1 2 3; do
        "$ROOT/scripts/kas" checkout "$cfg:tests/kas/ci.yml" && break
        [[ $try = 3 ]] && exit 1; sleep 30
    done
    # Once more on failure: a fetch that timed out or was reset usually works
    # the second time, and bitbake goes on from where it stopped.
    stopped="$CI_CACHE/.stopped"; rm -f "$stopped"
    ( "$ROOT/scripts/kas" --runtime-args "-v $MIRROR:/mirror:ro" build "$cfg:tests/kas/ci.yml" ||
      { [[ ! -e "$stopped" ]] || exit 1
        echo "ci-build: build failed, retrying once" >&2
        "$ROOT/scripts/kas" --runtime-args "-v $MIRROR:/mirror:ro" build "$cfg:tests/kas/ci.yml"; } ) &
    pid=$!
    ( sleep $((minutes * 60))
      echo "ci-build: time limit ($minutes min): stopping the build, keeping what it built" >&2
      touch "$stopped"
      docker ps -q | xargs -r docker kill --signal=INT >/dev/null
      sleep 120; docker ps -q | xargs -r docker kill >/dev/null ) &
    timer=$!
    rc=0; wait "$pid" || rc=$?
    kill "$timer" 2>/dev/null || true
    exit "$rc" ;;
keep)
    mkdir -p "$CI_CACHE/images/$2"
    cp -L "$DEPLOY/$IMG.wic.bz2" "$DEPLOY/$IMG.wic.bmap" "$DEPLOY/$IMG.manifest" "$CI_CACHE/images/$2/" ;;
save)
    # prune: only what this run used or built, with the database, so obsolete
    # objects drop out. Otherwise (a failed or stopped run) the old cache plus
    # what this run built: a failed run must not empty the cache.
    # Objects taken from the mirror are symlinks to its path in the container
    # (/mirror/...): link the mirror's file instead (same file system, no copy).
    find "$SSTATE" -name '*.lock' -delete 2>/dev/null || true
    new="$CI_CACHE/mirror.new"
    rm -rf "$new"; mkdir -p "$new"
    (cd "$SSTATE" && find . -mindepth 1 \( -type f -o -type l \) -print0) |
    while IFS= read -r -d '' f; do
        mkdir -p "$new/$(dirname "$f")"
        if [[ -L "$SSTATE/$f" ]]; then
            t="$(readlink "$SSTATE/$f")"
            if [[ "$t" == /mirror/* && -f "$MIRROR/${t#/mirror/}" ]]; then ln "$MIRROR/${t#/mirror/}" "$new/$f"; fi
        else
            ln "$SSTATE/$f" "$new/$f"
        fi
    done
    if [[ "${2:-}" != prune ]]; then
        (cd "$MIRROR" && find . -mindepth 1 -type f -print0) |
        while IFS= read -r -d '' f; do
            if [[ ! -e "$new/$f" ]]; then mkdir -p "$new/$(dirname "$f")"; ln "$MIRROR/$f" "$new/$f"; fi
        done
    fi
    rm -rf "$MIRROR"
    mv "$new" "$MIRROR"
    echo "cache to save: $(find "$MIRROR" -name 'sstate:*' | wc -l) objects, $(du -sh "$MIRROR" | cut -f1)" ;;
*)
    sed -n '2,8p' "$0" >&2; exit 2 ;;
esac
