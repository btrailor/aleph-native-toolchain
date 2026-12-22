#!/bin/bash
# package-toolchains.sh — build the toolchain tarballs and publish them as
# GitHub Release assets.
#
# The toolchains are BUILD OUTPUT, not re-fetchable artifacts: there is no
# upstream URL that produces an arm64 macOS AVR32 toolchain with the exact
# Atmel patch set, and the Blackfin one needs per-machine porting fixes.
# So the binaries are published as release assets rather than committed to
# the tree, alongside the recipe that reproduces them.
#
# USAGE
#   ./tools/package-toolchains.sh              # pack only
#   ./tools/package-toolchains.sh --publish    # pack, then upload a release
#
# CONFIGURATION (overridable from the environment)
#   SPIKE      the R&D working dir holding the built toolchains
#   REPO       GitHub repo (owner/name) to publish the release to
#   TAG        release tag to create/update (default: v1.0.0)
set -euo pipefail

SPIKE=${SPIKE:-/Users/brettgershon/aleph-toolchain-spike}
REPO=${REPO:-btrailor/aleph-native-toolchain}
TAG=${TAG:-v1.0.0}
STAGE=${STAGE:-$SPIKE/toolchain-pkg}

HERE=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$HERE/.." && pwd)

say() { printf '%s  %s\n' "$(date +%H:%M:%S)" "$*"; }

mkdir -p "$STAGE"

pack() {   # <name> <source-dir>
    local name=$1 src=$2
    [ -d "$src" ] || { say "  skip $name (no $src)"; return 1; }
    say "  packing $name from $src ..."
    tar -czf "$STAGE/$name.tar.gz" -C "$(dirname "$src")" "$(basename "$src")"
    local sz; sz=$(stat -f%z "$STAGE/$name.tar.gz")
    local sha; sha=$(shasum -a 256 "$STAGE/$name.tar.gz" | cut -d' ' -f1)
    say "    $name.tar.gz  $((sz/1048576)) MB  sha256=$sha"
}

say "=== AVR32 ==="
pack avr32-toolchain-3.4.3.820 "$SPIKE/avr32-tools-343820"

say "=== Blackfin ==="
pack blackfin-toolchain-adi-gcc8 "$SPIKE/bfin-toolchain"
pack blackfin-headers "$SPIKE/bfin-inc"

say "=== checksums ==="
( cd "$STAGE" && shasum -a 256 ./*.tar.gz > SHA256SUMS )
cp "$STAGE/SHA256SUMS" "$REPO_ROOT/SHA256SUMS"
cat "$STAGE/SHA256SUMS"

say "=== contents ==="
ls -la "$STAGE"/*.tar.gz | awk 'NR>0 {printf "  %-46s %10.1f MB\n", $NF, $5/1048576}'

if [ "${1:-}" = "--publish" ]; then
    say "=== publishing release $TAG to $REPO ==="
    # The release notes live in the tree so they can be edited and re-used.
    NOTES=${NOTES:-$REPO_ROOT/tools/RELEASE_NOTES.md}
    if [ ! -f "$NOTES" ]; then
        say "  ERROR: no release notes at $NOTES"
        exit 1
    fi
    # `--clobber` so re-running replaces the assets rather than failing.
    NO_PROXY='*' gh release upload "$TAG" "$STAGE"/*.tar.gz \
        --repo "$REPO" --clobber
    NO_PROXY='*' gh release edit "$TAG" --repo "$REPO" \
        --title "Native arm64 macOS toolchains for Aleph" \
        --notes-file "$NOTES"
    say "  published: $(NO_PROXY='*' gh release view "$TAG" --repo "$REPO" --json url -q .url)"
fi

say "=== done ==="
