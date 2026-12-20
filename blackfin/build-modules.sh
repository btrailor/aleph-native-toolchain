#!/bin/bash
# Build all Aleph Blackfin modules using the PROJECT'S OWN Makefiles, with
# the native ADI GCC 8 toolchain and ZERO ADI proprietary binaries.
#
# Vendor-library substitution:
#   - libbfdsp.a / libbffastfp.a  -> EMPTY stub archives on the link line
#   - _float_to_fr32              -> our clean-room, exhaustively bit-identical
#                                    reimplementation (float_to_fr32.c)
#   - __builtin_bfin_circptr      -> our reimplementation (bfin_circptr.c);
#                                    ADI GCC 4.3.5 expands this inline, ADI
#                                    GCC 8.0.0 does not provide it at all
#   - the 18 standard soft-float helpers -> the native toolchain's own libgcc
#
# Repo-bug workarounds (the module tree, NOT the toolchain, is at fault):
#   - mix: modules/mix/mix.lds has no SECTIONS. Every other module's lds is
#     the same Blackfin script; use modules/lines/lines.lds as the template.
#   - pitch_shift: its dacs.c includes "dac.h", which lives in libavr32/src
#     (an AVR32 tree). The working modules/grains has that include commented
#     out. We add libavr32/src to the include path.
#   - varilines: references the type `filter_ramp_tog`, which does not exist
#     anywhere in this tree or upstream. NOT buildable here by anyone.
set -u

BFIN=/tmp/avr32spike/bfinadi/install
BIN=$BFIN/bin
NEWLIB=$BFIN/bfin-elf/lib
LIBGCCDIR=$BFIN/lib/gcc/bfin-elf/8.0.0
LDR=/tmp/avr32spike/ldr-test
ALEPH=/Users/brettgershon/aleph-toolchain-spike/aleph
SPK=/Users/brettgershon/aleph-toolchain-spike
OUT=$SPK/bfin-native-build
INC=$SPK/bfin-inc

mkdir -p "$OUT" "$OUT/libs"

$BIN/bfin-elf-gcc -mcpu=bf533 -O3 -Wall -c -o "$OUT/fr32.o"    "$SPK/float_to_fr32.c" || exit 1
$BIN/bfin-elf-gcc -mcpu=bf533 -O3 -Wall -c -o "$OUT/circptr.o" "$SPK/bfin_circptr.c" || exit 1

rm -f "$OUT/libs/libbfdsp.a" "$OUT/libs/libbffastfp.a"
$BIN/bfin-elf-ar rcs "$OUT/libs/libbfdsp.a" 2>/dev/null
$BIN/bfin-elf-ar rcs "$OUT/libs/libbffastfp.a" 2>/dev/null

for l in "$NEWLIB"/libm.a "$NEWLIB"/libc.a "$NEWLIB"/libnosys.a; do
    [ -f "$l" ] && ln -sf "$l" "$OUT/libs/$(basename "$l")"
done

cat > "$OUT/bfin-elf-ldr" <<EOF
#!/bin/bash
exec $LDR "\$@"
EOF
chmod +x "$OUT/bfin-elf-ldr"

MODULES=${*:-"acid analyser dacs dsyn fmsynth grains lines mix monosynth pitch_shift tape varilines voder waves"}

SUMMARY="$OUT/summary.txt"
: > "$SUMMARY"

for M in $MODULES; do
    echo "=============================================================="
    echo "MODULE: $M"
    MDIR="$ALEPH/modules/$M"
    cd "$MDIR" || continue
    rm -f "$M" "$M.ldr"

    # WORKAROUND (repo bug): mix.lds is a stub with no SECTIONS. Every other
    # module ships the same Blackfin linker script, so borrow lines.lds.
    LDS="$MDIR/$M.lds"
    if ! grep -q "SECTIONS" "$LDS" 2>/dev/null; then
        for cand in "$ALEPH/modules/lines/lines.lds" "$ALEPH/modules/acid/acid.lds"; do
            if [ -f "$cand" ]; then
                /bin/cp -f "$cand" "$MDIR/$M.lds"
                echo "  (repo bug: $M.lds has no SECTIONS — substituted $(basename "$cand"))"
                LDS="$MDIR/$M.lds"
                break
            fi
        done
    fi

    PATH="$OUT:$PATH" \
    make \
        CC="$BIN/bfin-elf-gcc" \
        LDR="$OUT/bfin-elf-ldr" \
        CFLAGS="-Wall -mcpu=bf533 -I$ALEPH/bfin_lib/src -I$ALEPH/bfin_lib/src/libfixmath -I$ALEPH/common -I$ALEPH/dsp -I$MDIR -I$ALEPH/libavr32/src -I$INC -O3 -D ARCH_BFIN=1 -D MAJ=1 -D MIN=0 -D REV=0" \
        LDFLAGS="-mcpu=bf533 -L$OUT/libs -L$LIBGCCDIR $OUT/fr32.o $OUT/circptr.o" \
        > "$OUT/$M.build.log" 2>&1

    if [ -f "$M" ]; then
        TEXT=$($BIN/bfin-elf-size -A "$M" | awk '/^\.text/{print $2}')
        if [ -f "$M.ldr" ]; then
            LDZ=$(stat -f%z "$M.ldr")
            echo "  OK   .text=$TEXT  ldr=$LDZ"
            printf "%-12s OK  text=%-8s ldr=%-8s\n" "$M" "$TEXT" "$LDZ" >> "$SUMMARY"
            cp "$M.ldr" "$OUT/$M.ldr"
        else
            echo "  LINK OK (.text=$TEXT) but no LDR"
            printf "%-12s NO-LDR text=%s\n" "$M" "$TEXT" >> "$SUMMARY"
        fi
    else
        echo "  FAILED:"
        grep -iE "error|undefined reference|cannot find" "$OUT/$M.build.log" | head -4 | sed 's/^/    /'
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
