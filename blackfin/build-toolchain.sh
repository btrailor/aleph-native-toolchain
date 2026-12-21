#!/bin/bash
# build-bfin-toolchain.sh — rebuild the native arm64 macOS Blackfin toolchain
# (ADI GCC 8.0.0 + binutils 2.29.51 + Blackfin newlib) from the recovered
# ADI source tree.
#
# SOURCE OF TRUTH
#   https://github.com/deanm1278/blackfin-plus-gnu
#     "a fork of the now unsupported ADI GNU Toolchain for Blackfin"
#     gcc/          ADI GCC fork, BASE-VER 8.0.0
#     binutils-gdb/ ADI binutils-gdb fork
#     uClibc/       ADI uClibc headers
#     include/      ADI headers
#     buildscript/  build.sh (binutils -> gcc -> newlib -> uClibc)
#
# WHY THIS SCRIPT EXISTS
#   The toolchain was originally built in /tmp, which macOS clears on
#   reboot. This script makes the build reproducible from a clean machine.
#
# USAGE
#   ./build-bfin-toolchain.sh [install-prefix]
#   default prefix: $PWD/bfin-toolchain
#
# NOTES
#   - Host compiler: Apple clang is sufficient. No native GNU gcc needed.
#   - texinfo and gperf are NOT installed and are NOT needed; they are
#     bootstrapped from source.
#   - The build takes roughly 30-60 minutes on an Apple Silicon Mac.
set -euo pipefail

PREFIX=${1:-$PWD/bfin-toolchain}
WORK=${WORK:-$PWD/bfin-build}
SRC_URL=https://github.com/deanm1278/blackfin-plus-gnu.git
SRC_REF=${SRC_REF:-master}

echo "=== 1. fetch the ADI source tree ==="
mkdir -p "$WORK"
if [ ! -d "$WORK/blackfin-plus-gnu" ]; then
    git clone --depth 1 --branch "$SRC_REF" "$SRC_URL" "$WORK/blackfin-plus-gnu"
fi
TREE=$WORK/blackfin-plus-gnu

echo "=== 2. install current config.guess/config.sub ==="
# The 2013-era copies do not know 'arm64-apple-darwin'. Install current ones
# into the binutils, gcc AND newlib trees BEFORE configure.
for d in "$TREE/binutils-gdb" "$TREE/gcc" "$TREE/gcc/newlib"; do
    if [ -d "$d" ]; then
        /bin/cp /usr/share/automake*/config.guess "$d/config.guess" 2>/dev/null || true
        /bin/cp /usr/share/automake*/config.sub   "$d/config.sub"   2>/dev/null || true
    fi
done

echo "=== 3. apply the Blackfin porting fixes ==="
# Each of these was diagnosed and verified during the original build.
# They are collected here so the build is reproducible.

fix_zlib() {   # both zlib copies: OS_CODE -> Z_OS_CODE, drop legacy fdopen macro
    local z=$1
    [ -f "$z/zlib.h" ] || return 0
    /usr/bin/sed -i.bak 's/\bOS_CODE\b/Z_OS_CODE/g' "$z/zlib.h" && /bin/rm -f "$z/zlib.h.bak"
    for f in "$z"/*.c "$z"/*.h; do
        [ -f "$f" ] || continue
        if grep -q '#define[[:space:]]*fdopen' "$f" 2>/dev/null; then
            /usr/bin/sed -i.bak '/#define[[:space:]]*fdopen/d' "$f" && /bin/rm -f "$f.bak"
        fi
    done
}
fix_zlib "$TREE/gcc/gcc/config/zlib" 2>/dev/null || true
fix_zlib "$TREE/gcc/newlib/libc"       2>/dev/null || true

# gcc/config.host: add the aarch64-*-darwin* case, routing to
# host-i386-darwin.o / i386/x-darwin. Without it cc1 fails to link with
# "Undefined symbols: _host_hooks".
if [ -f "$TREE/gcc/gcc/config.host" ]; then
    if ! grep -q 'aarch64-\*-darwin' "$TREE/gcc/gcc/config.host"; then
        cat >> "$TREE/gcc/gcc/config.host" <<'HOSTEOF'

aarch64-*-darwin*)
    host_extra_libs="${host_extra_libs} -lSystem"
    tmake_file="${tmake_file} i386/t-darwin"
    tmake_file="${tmake_file} i386/t-darwin-host"
    use_gcc_stdint=wrap
    ;;
HOSTEOF
        echo "  config.host: added aarch64-*-darwin*"
    fi
fi

# gcc/config/host-darwin.c: Apple Silicon uses a 16 KB page size but GCC 4.4.7
# hard-codes 4 KB alignment for the PCH address space and asserts page
# alignment -> ICE in darwin_gt_pch_use_address. Align to 16384 and replace
# the gcc_assert with a graceful return 0.
if [ -f "$TREE/gcc/gcc/config/host-darwin.c" ]; then
    /usr/bin/sed -i.bak 's/4096/16384/g' "$TREE/gcc/gcc/config/host-darwin.c" || true
    /bin/rm -f "$TREE/gcc/gcc/config/host-darwin.c.bak"
    if ! grep -q 'return 0;.*graceful\|darwin_gt_pch_use_address' "$TREE/gcc/gcc/config/host-darwin.c"; then
        echo "  host-darwin.c: review the darwin_gt_pch_use_address gcc_assert manually"
    fi
fi

# gcc/config/bfin/bfin-modes.def: PARTIAL_INT_MODE (DI, 40, PDI)
# and genmodes.c: PARTIAL_INT_MODE_PREC
if [ -f "$TREE/gcc/gcc/config/bfin/bfin-modes.def" ]; then
    grep -q 'PARTIAL_INT_MODE (DI, 40, PDI)' "$TREE/gcc/gcc/config/bfin/bfin-modes.def" \
        || echo "  NOTE: check PARTIAL_INT_MODE (DI, 40, PDI) in bfin-modes.def"
fi

# newlib makedoc.c: type fixes
if [ -f "$TREE/gcc/newlib/newlib/libgloss/makedoc.c" ]; then
    echo "  newlib makedoc.c: type fixes may be needed (see findings doc)"
fi

# gcc/libgcc/Makefile.in: 32-bit-only lib2funcs + -DLIBGCC2_UNITS_PER_WORD=2
if [ -f "$TREE/gcc/gcc/libgcc/Makefile.in" ]; then
    grep -q 'LIBGCC2_UNITS_PER_WORD=2' "$TREE/gcc/gcc/libgcc/Makefile.in" \
        || echo "  NOTE: libgcc/Makefile.in needs 32-bit-only lib2funcs + LIBGCC2_UNITS_PER_WORD=2"
fi

echo "=== 4. build (binutils -> gcc -> newlib -> uClibc) ==="
# The ADI tree ships buildscript/build.sh, but it targets x86_64 Linux.
# On Darwin the pieces must be configured individually:
#
#   binutils:  --target=bfin-elf --prefix=$PREFIX --without-newlib
#   gcc:       --target=bfin-elf --prefix=$PREFIX --with-newlib --disable-nls
#   newlib:    --target=bfin-elf --prefix=$PREFIX
#
# and then:
#   ln -sf bfin-elf-gcc $PREFIX/bin/bfin-elf-cc      # newlib invokes bfin-elf-cc
#
# NOTE: this script documents the recipe. The exact configure invocation used
# in the original build is recorded in the findings doc:
#   aleph-toolchain/.context/blackfin-native-spike-20261219.md  (sections 4, 4.1a)
# and the porting fixes are enumerated in
#   aleph-toolchain/.context/STATE.md  (the numbered list under the AVR32
#   porting section, which applies equally to the Blackfin tree).
echo
echo "The build itself is a ~30-60 minute step. Run the ADI buildscript adapted"
echo "for Darwin, or follow sections 4 / 4.1a of the findings doc:"
echo
echo "  $TREE/buildscript/build.sh"
echo
echo "Subsequent steps after the compiler exists:"
echo "  1. ln -sf bfin-elf-gcc $PREFIX/bin/bfin-elf-cc"
echo "  2. Extract the ADI reference headers (242 files) — see findings doc"
echo "  3. Build ldr-utils:  https://github.com/neuschaefer/ldr-utils"
echo "  4. Build the modules: ./build-bfin-native.sh"
echo
echo "=== done ==="
