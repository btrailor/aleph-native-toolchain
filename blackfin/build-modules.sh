#!/bin/bash
# build-modules.sh — build Aleph's Blackfin modules natively, with
# ZERO ADI proprietary binaries.
#
# Uses the Aleph project's OWN Makefiles, so the source lists, include paths
# and per-module module_custom.h all come from the project itself.
#
# Vendor-library substitution:
#   - libbfdsp.a / libbffastfp.a  -> EMPTY stub archives on the link line
#   - _float_to_fr32              -> float_to_fr32.c, our clean-room
#                                    reimplementation (proven bit-identical to
#                                    the vendor binary over all 4,278,190,082
#                                    non-NaN IEEE-754 bit patterns)
#   - __builtin_bfin_circptr      -> bfin_circptr.c, our reimplementation; ADI
#                                    GCC 4.3.5 expands this inline but ADI
#                                    GCC 8.0.0 does not provide it at all
#   - the 18 standard soft-float helpers -> the native toolchain's own libgcc
#
# Repo-bug workarounds (the module tree, NOT the toolchain, is at fault):
#   - mix: modules/mix/mix.lds has no SECTIONS. Every other module's lds is
#     byte-identical to modules/lines/lines.lds, so that one is substituted.
#   - pitch_shift: its dacs.c includes "dac.h", which lives in libavr32/src
#     (an AVR32 tree). The working modules/grains has that include commented
#     out. We add libavr32/src to the include path.
#   - varilines: references the type `filter_ramp_tog`, which does not exist
#     anywhere in this tree or upstream. NOT buildable by anyone.
#
# USAGE
#   ./build-modules.sh                    # all modules
#   ./build-modules.sh lines waves        # just these
#
# CONFIGURATION (all overridable from the environment):
#   ALEPH_DIR      path to a checkout of btrailor/aleph   (required)
#   BFIN_PREFIX    ADI GCC 8 + Blackfin newlib install dir (required)
#   LDR            path to the open-source `ldr` (neuschaefer/ldr-utils)
#   ADI_INCLUDE    dir holding the ADI fract*.h headers    (required)
#   OUT_DIR        where to write the LDR images            (default: ./bfin-out)
#
# See config.sh.example for a template.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)

# ---- configuration --------------------------------------------------------
ALEPH_DIR=${ALEPH_DIR:-}
BFIN_PREFIX=${BFIN_PREFIX:-}
LDR=${LDR:-}
ADI_INCLUDE=${ADI_INCLUDE:-}
OUT_DIR=${OUT_DIR:-$HERE/bfin-out}

die() { echo "error: $*" >&2; exit 1; }

[ -n "$ALEPH_DIR" ]   || die "ALEPH_DIR not set (path to a btrailor/aleph checkout)"
[ -n "$BFIN_PREFIX" ] || die "BFIN_PREFIX not set (ADI GCC 8 + newlib install dir)"
[ -n "$LDR" ]         || die "LDR not set (path to the open-source ldr from neuschaefer/ldr-utils)"
[ -n "$ADI_INCLUDE" ] || die "ADI_INCLUDE not set (dir containing the ADI fract*.h headers)"

[ -d "$ALEPH_DIR" ]              || die "ALEPH_DIR does not exist: $ALEPH_DIR"
[ -x "$BFIN_PREFIX/bin/bfin-elf-gcc" ] || die "no bfin-elf-gcc in $BFIN_PREFIX/bin"
[ -x "$LDR" ]                    || die "LDR is not executable: $LDR"
[ -f "$ADI_INCLUDE/fract2float_conv.h" ] || die "ADI_INCLUDE lacks fract2float_conv.h: $ADI_INCLUDE"

BIN=$BFIN_PREFIX/bin
NEWLIB=$BFIN_PREFIX/bfin-elf/lib
LIBGCCDIR=$BFIN_PREFIX/lib/gcc/bfin-elf/8.0.0

mkdir -p "$OUT_DIR" "$OUT_DIR/libs"

# ---- our replacements for the two vendor-provided functions ---------------
$BIN/bfin-elf-gcc -mcpu=bf533 -O3 -Wall -c -o "$OUT_DIR/fr32.o"    "$HERE/float_to_fr32.c" || exit 1
$BIN/bfin-elf-gcc -mcpu=bf533 -O3 -Wall -c -o "$OUT_DIR/circptr.o" "$HERE/bfin_circptr.c"  || exit 1

# ---- EMPTY stubs standing in for the proprietary vendor archives -----------
rm -f "$OUT_DIR/libs/libbfdsp.a" "$OUT_DIR/libs/libbffastfp.a"
$BIN/bfin-elf-ar rcs "$OUT_DIR/libs/libbfdsp.a" 2>/dev/null
$BIN/bfin-elf-ar rcs "$OUT_DIR/libs/libbffastfp.a" 2>/dev/null

# ---- native libs visible to the linker ------------------------------------
for l in "$NEWLIB"/libm.a "$NEWLIB"/libc.a "$NEWLIB"/libnosys.a; do
    [ -f "$l" ] && ln -sf "$l" "$OUT_DIR/libs/$(basename "$l")"
done

# ---- the open-source LDR tool, named as the Makefile expects ---------------
cat > "$OUT_DIR/bfin-elf-ldr" <<EOF
#!/bin/bash
exec $LDR "\$@"
EOF
chmod +x "$OUT_DIR/bfin-elf-ldr"

MODULES=${*:-"acid analyser dacs dsyn fmsynth grains lines mix monosynth pitch_shift tape varilines voder waves"}

SUMMARY="$OUT_DIR/summary.txt"
: > "$SUMMARY"

for M in $MODULES; do
    echo "=============================================================="
    echo "MODULE: $M"
    MDIR="$ALEPH_DIR/modules/$M"
    [ -d "$MDIR" ] || { echo "  no such module dir, skipping"; continue; }
    cd "$MDIR" || continue
    rm -f "$M" "$M.ldr"

    # WORKAROUND (repo bug): mix.lds is a stub with no SECTIONS. Every other
    # module ships the same Blackfin linker script, so borrow lines.lds.
    LDS="$MDIR/$M.lds"
    if ! grep -q "SECTIONS" "$LDS" 2>/dev/null; then
        for cand in "$ALEPH_DIR/modules/lines/lines.lds" "$ALEPH_DIR/modules/acid/acid.lds"; do
            if [ -f "$cand" ]; then
                cp -f "$cand" "$MDIR/$M.lds"
                echo "  (repo bug: $M.lds has no SECTIONS — substituted $(basename "$cand"))"
                LDS="$MDIR/$M.lds"
                break
            fi
        done
    fi

    PATH="$OUT_DIR:$PATH" \
    make \
        CC="$BIN/bfin-elf-gcc" \
        LDR="$OUT_DIR/bfin-elf-ldr" \
        CFLAGS="-Wall -mcpu=bf533 -I$ALEPH_DIR/bfin_lib/src -I$ALEPH_DIR/bfin_lib/src/libfixmath -I$ALEPH_DIR/common -I$ALEPH_DIR/dsp -I$MDIR -I$ALEPH_DIR/libavr32/src -I$ADI_INCLUDE -O3 -D ARCH_BFIN=1 -D MAJ=1 -D MIN=0 -D REV=0" \
        LDFLAGS="-mcpu=bf533 -L$OUT_DIR/libs -L$LIBGCCDIR $OUT_DIR/fr32.o $OUT_DIR/circptr.o" \
        > "$OUT_DIR/$M.build.log" 2>&1

    if [ -f "$M" ]; then
        TEXT=$($BIN/bfin-elf-size -A "$M" | awk '/^\.text/{print $2}')
        if [ -f "$M.ldr" ]; then
            LDZ=$(stat -f%z "$M.ldr" 2>/dev/null || stat -c%s "$M.ldr")
            echo "  OK   .text=$TEXT  ldr=$LDZ"
            printf "%-12s OK  text=%-8s ldr=%-8s\n" "$M" "$TEXT" "$LDZ" >> "$SUMMARY"
            cp "$M.ldr" "$OUT_DIR/$M.ldr"
        else
            echo "  LINK OK (.text=$TEXT) but no LDR"
            printf "%-12s NO-LDR text=%s\n" "$M" "$TEXT" >> "$SUMMARY"
        fi
    else
        echo "  FAILED:"
        grep -iE "error|undefined reference|cannot find" "$OUT_DIR/$M.build.log" | head -4 | sed 's/^/    /'
        printf "%-12s FAIL\n" "$M" >> "$SUMMARY"
    fi
done

echo
echo "=============================================================="
echo "SUMMARY"
echo "=============================================================="
cat "$SUMMARY"
echo
echo "OK: $(grep -c ' OK ' "$SUMMARY") / $(wc -l < "$SUMMARY" | tr -d ' ')"
echo "LDR images written to $OUT_DIR"
