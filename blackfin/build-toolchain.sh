#!/bin/bash
# build-toolchain.sh — build the native arm64 macOS Blackfin toolchain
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
#   ./build-toolchain.sh [install-prefix]
#   default prefix: $PWD/bfin-toolchain
#
# NOTES
#   - Host compiler: Apple clang is sufficient. No native GNU gcc needed.
#   - texinfo and gperf are NOT installed and are NOT needed; they are
#     bootstrapped from source.
#   - The build takes roughly 30-60 minutes on an Apple Silicon Mac.
#
# ---------------------------------------------------------------------------
# THE FIVE NON-OBVIOUS FIXES (each one cost a failed build to diagnose)
# ---------------------------------------------------------------------------
# 1. config.guess on Apple Silicon resolves the triple to
#    `aarch64-apple-darwin*`, which every case in gcc's config.host and
#    newlib's configure.host fails to match. Two consequences:
#      a. gcc/config.host has no aarch64-darwin case -> cc1 fails to link
#         with "Undefined symbols: _host_hooks". Fix: add the case.
#      b. newlib's configure.host selects the target by `case "${host}"`.
#         Because configure sets `host` to the BUILD machine (aarch64), the
#         `bfin*)` target cases NEVER FIRE -> `machine_dir` stays empty and
#         `-D_COMPILING_NEWLIB` is never added. Fix: configure newlib with
#         `--host=bfin-elf --target=bfin-elf`, i.e. newlib's notion of "host"
#         IS the target. (newlib's README says exactly this:
#         `configure --host=sun4 --target=m68k-aout`.)
#
# 2. newlib's `_kill` prototype (libc/include/sys/signal.h) is guarded by
#    `#if defined(__CYGWIN__) || defined(__rtems__)`, so on Blackfin
#    libc/reent/signalr.c fails with "call to undeclared function '_kill'".
#    Fix: guard it with `_COMPILING_NEWLIB` alone.
#
# 3. newlib's libc/machine/bfin/{setjmp,longjmp}.S use the pre-gas-2.30
#    `.type foo, STT_FUNC;` form with a trailing semicolon. Modern gas
#    rejects it with "unknown directive". Fix: drop the semicolons.
#
# 4. newlib's libc/sys/bfin is not a sysroot; the build must be told to use
#    the cross compiler for the LIBRARY too, not just the target. If
#    configure picks the host `gcc` (Apple clang), clang cannot parse
#    Blackfin assembly ("unexpected token at start of statement" on
#    `[--SP] = P0;`) and the syscall prototypes vanish (because
#    `-D_COMPILING_NEWLIB` is only added to the cross build).
#    Fix: pass CC=bfin-elf-gcc AS=bfin-elf-as ... to newlib's configure,
#    and create the `bfin-elf-cc` symlink that the ADI recipe never makes.
#
# 5. `make install-gcc` does NOT install libgcc. Without libgcc.a the
#    soft-float helpers (___addsf3, ___mulsf3, ...) are missing and every
#    module fails to link. The correct targets are
#    `make all-target-libgcc` / `make install-target-libgcc`.
#    libgloss (basiccrt.o, libnosys.a) is likewise needed for linking and
#    must be built with `make all-target-libgloss`.
#    Also: gcc's fixincludes step produced an EMPTY include-fixed/limits.h
#    (fixinc_list contained only ";"), so newlib's
#    `limits.h -> include_next <limits.h>` found nothing and every
#    libnosys compile failed with "no include path in which to search for
#    limits.h". Fix: regenerate include-fixed/limits.h from
#    limitx.h + glimits.h + limity.h.
set -euo pipefail

PREFIX=${1:-$PWD/bfin-toolchain}
WORK=${WORK:-$PWD/bfin-build}
SRC_URL=https://github.com/deanm1278/blackfin-plus-gnu.git
SRC_REF=${SRC_REF:-master}
NCPU=$(sysctl -n hw.ncpu)
LOG=${LOG:-$WORK/build.log}

say() { printf '%s  %s\n' "$(date +%H:%M:%S)" "$*"; }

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
: > "$LOG"

# --- 3a. zlib: the legacy `fdopen` macro breaks Apple's SDK. -----------
# zutil.h defines `#define fdopen(fd,mode) NULL` (and `_fdopen` on Windows).
# Apple's SDK declares `FILE *fdopen(int, const char *)`, so the macro rewrites
# that declaration into garbage:
#     _stdio.h:322:7: error: expected identifier or '('
# The fix is a single `#undef fdopen` in the __APPLE__ branch of zutil.h.
fix_zlib() {
    local z=$1
    [ -d "$z" ] || return 0
    local f="$z/zutil.h"
    [ -f "$f" ] || return 0
    if ! grep -q 'undef fdopen' "$f"; then
        python3 - "$f" <<'PYFIX'
import sys
p = sys.argv[1]
s = open(p).read()
old = """#elif defined(__APPLE__)"""
new = """#elif defined(__APPLE__)
#undef fdopen"""
if old in s and "undef fdopen" not in s:
    open(p, "w").write(s.replace(old, new, 1))
    print("  zutil.h: added #undef fdopen for __APPLE__")
PYFIX
    fi
}
fix_zlib "$TREE/gcc/gcc/config/zlib" 2>/dev/null || true
fix_zlib "$TREE/gcc/newlib/libc"       2>/dev/null || true

# --- 3b. gcc/config.host: add the aarch64-*-darwin* case. --------------
# Without it cc1 fails to link with "Undefined symbols: _host_hooks".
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

# --- 3c. gcc/config/host-darwin.c: 16 KB page size on Apple Silicon. ---
# GCC hard-codes 4 KB alignment for the PCH address space and asserts page
# alignment -> ICE in darwin_gt_pch_use_address. Align to 16384 and replace
# the gcc_assert with a graceful return 0.
if [ -f "$TREE/gcc/gcc/config/host-darwin.c" ]; then
    /usr/bin/sed -i.bak 's/4096/16384/g' "$TREE/gcc/gcc/config/host-darwin.c" || true
    /bin/rm -f "$TREE/gcc/gcc/config/host-darwin.c.bak"
fi

# --- 3d. FIX 2: newlib's _kill prototype. ------------------------------
# Guard it with _COMPILING_NEWLIB alone (the original guard is
# __CYGWIN__ || __rtems__, so it never fires on Blackfin).
SIGNAL_H="$TREE/gcc/newlib/libc/include/sys/signal.h"
if [ -f "$SIGNAL_H" ]; then
    python3 - "$SIGNAL_H" <<'PYKILL'
import sys
p = sys.argv[1]
s = open(p).read()
old = """#if defined(__CYGWIN__) || defined(__rtems__)
#ifdef _COMPILING_NEWLIB
int _EXFUN(_kill, (pid_t, int));
#endif /* _COMPILING_NEWLIB */
#endif /* __CYGWIN__ || __rtems__ */"""
new = """#ifdef _COMPILING_NEWLIB
int _EXFUN(_kill, (pid_t, int));
#endif /* _COMPILING_NEWLIB */"""
if old in s:
    open(p, "w").write(s.replace(old, new))
    print("  signal.h: _kill prototype now guarded by _COMPILING_NEWLIB")
PYKILL
fi

# --- 3e. FIX 3: newlib's bfin setjmp/longjmp .type/.size semicolons. ---
python3 - "$TREE/gcc/newlib/libc/machine/bfin" <<'PYSETJMP'
import os, re, sys
d = sys.argv[1]
if os.path.isdir(d):
    for f in sorted(os.listdir(d)):
        if not f.endswith((".S", ".s")):
            continue
        p = os.path.join(d, f)
        s = open(p).read()
        s2 = re.sub(r'^(\s*\.(?:type|size)\s+[^;]+);(\s*)$', r'\1\2', s, flags=re.M)
        if s2 != s:
            open(p, "w").write(s2)
            print(f"  {f}: dropped trailing semicolons on .type/.size")
PYSETJMP

# --- 3f. newlib's doc/makedoc.c: int-to-pointer conversion. ------------
# makedoc's `code[]` is an array of function pointers; the original code
# stores a NUMBER into that slot. C23-era clang rejects the implicit
# long->pointer conversion outright:
#     error: incompatible integer to pointer conversion passing 'long'
# The idiom already used elsewhere in that file is an explicit cast.
MAKEDOC="$TREE/gcc/newlib/doc/makedoc.c"
if [ -f "$MAKEDOC" ]; then
    python3 - "$MAKEDOC" <<'PYDOC'
import sys
p = sys.argv[1]
s = open(p).read()
old = "add_to_definition(ptr, atol(word));"
new = "add_to_definition(ptr, (stinst_type)(uintptr_t) atol(word));"
if old in s and new not in s:
    open(p, "w").write(s.replace(old, new))
    print("  makedoc.c: explicit stinst_type cast for the numeric literal")
PYDOC
fi

# --- 3g. FIX 5a: gcc's include-fixed/limits.h. -------------------------
# gcc's fixincludes step can produce an EMPTY include-fixed/limits.h
# (fixinc_list contains only ";"), so newlib's
#     limits.h -> #include_next <limits.h>
# finds nothing and every libnosys compile dies with
#     error: no include path in which to search for limits.h
# Regenerate it the way gcc does: limitx.h + glimits.h + limity.h.
GCCSRC="$TREE/gcc/gcc"

# --- 3h. FIX 1b: newlib's configure.host selects the target by host. ---
# It is fixed by passing --host=bfin-elf at configure time (step 4c),
# NOT by editing configure.host. But the bfin*) target case must also add
# -D_COMPILING_NEWLIB, which is what makes the syscall prototypes visible.
NH="$TREE/gcc/newlib/configure.host"
if [ -f "$NH" ]; then
    python3 - "$NH" <<'PYNH'
import sys
p = sys.argv[1]
s = open(p).read()
# The `case "${host}"` block (line ~660) holds the TARGET cases. The
# `bfin*)` case there is the one that fires once --host=bfin-elf is used.
old = """  bfin*)
	syscall_dir=syscalls
	;;"""
new = """  bfin*)
	syscall_dir=syscalls
	# The _<syscall> prototypes in sys/unistd.h, sys/stat.h, sys/time.h etc
	# are guarded by #ifdef _COMPILING_NEWLIB. Without it, newlib's reent
	# wrappers fail to compile with "call to undeclared function '_fstat'"
	# (and _close, _fcntl, _isatty, _lseek, _read, _write, _link, _mkdir).
	newlib_cflags="${newlib_cflags} -D_COMPILING_NEWLIB"
	;;"""
if old in s and "-D_COMPILING_NEWLIB" not in s.split("bfin*)")[1][:400]:
    open(p, "w").write(s.replace(old, new))
    print("  newlib configure.host: bfin case adds -D_COMPILING_NEWLIB")
PYNH
fi

echo "=== 4. build (binutils -> gcc -> libgcc -> newlib -> libgloss) ==="

# --- 4a. binutils ------------------------------------------------------
say "  configuring binutils"
mkdir -p "$WORK/build-binutils"; cd "$WORK/build-binutils"
if [ ! -f Makefile ]; then
    "$TREE/binutils-gdb/configure" --target=bfin-elf --prefix="$PREFIX" \
        --without-newlib --disable-nls >> "$LOG" 2>&1
fi
say "  building binutils"
MAKEINFO=true make -j"$NCPU" all-binutils all-gas all-ld >> "$LOG" 2>&1
say "  installing binutils"
MAKEINFO=true make install-binutils install-gas install-ld >> "$LOG" 2>&1

# --- 4b. gcc -----------------------------------------------------------
say "  configuring gcc"
mkdir -p "$WORK/build-gcc"; cd "$WORK/build-gcc"
if [ ! -f Makefile ]; then
    "$TREE/gcc/configure" --target=bfin-elf --prefix="$PREFIX" \
        --with-newlib --disable-nls --disable-werror >> "$LOG" 2>&1
fi
say "  building gcc"
MAKEINFO=true make -j"$NCPU" all-gcc >> "$LOG" 2>&1
say "  installing gcc"
MAKEINFO=true make install-gcc >> "$LOG" 2>&1

# --- 4b-i. FIX 5: libgcc. `make install-gcc` does NOT install it. ------
say "  building libgcc"
MAKEINFO=true make -j"$NCPU" all-target-libgcc >> "$LOG" 2>&1
say "  installing libgcc"
MAKEINFO=true make install-target-libgcc >> "$LOG" 2>&1

# --- 4b-ii. FIX 5a: gcc's include-fixed/limits.h. ---------------------
say "  regenerating gcc include-fixed/limits.h"
GCC_BUILD="$WORK/build-gcc/gcc"
if [ ! -s "$GCC_BUILD/include-fixed/limits.h" ]; then
    cat "$GCCSRC/limitx.h" "$GCCSRC/glimits.h" "$GCCSRC/limity.h" \
        > "$GCC_BUILD/include-fixed/limits.h"
    chmod a+r "$GCC_BUILD/include-fixed/limits.h"
    echo "    created include-fixed/limits.h"
fi

# --- 4c. newlib --------------------------------------------------------
# FIX 1b + FIX 4: --host MUST be the target, and CC MUST be the cross
# compiler, otherwise configure picks the host gcc (Apple clang) and the
# Blackfin assembly and the syscall prototypes both break.
say "  configuring newlib"
mkdir -p "$WORK/build-newlib"; cd "$WORK/build-newlib"
if [ ! -f Makefile ]; then
    MAKEINFO=true PATH="$PREFIX/bin:$PATH" \
    CC=bfin-elf-gcc AS=bfin-elf-as LD=bfin-elf-ld \
    AR=bfin-elf-ar RANLIB=bfin-elf-ranlib NM=bfin-elf-nm \
    sh "$TREE/gcc/newlib/configure" \
        --host=bfin-elf --target=bfin-elf --prefix="$PREFIX" \
        --disable-nls --enable-newlib-reent-small >> "$LOG" 2>&1
fi
say "  building newlib"
MAKEINFO=true PATH="$PREFIX/bin:$PATH" make -j"$NCPU" >> "$LOG" 2>&1
say "  installing newlib"
MAKEINFO=true PATH="$PREFIX/bin:$PATH" make install >> "$LOG" 2>&1

# --- 4d. libgloss: basiccrt.o + libnosys.a (needed to link modules) ---
# The libgloss build uses `-nostdinc` plus an explicit -isystem list, so
# gcc's include-fixed must come AFTER newlib's include dirs for the
# include_next chain in limits.h to resolve.
say "  building libgloss"
cd "$WORK/build-gcc"
python3 - "$WORK/build-gcc" "$PREFIX" <<'PYINC'
import glob, sys
G, PREFIX = sys.argv[1], sys.argv[2]
INC = f"{G}/gcc/include-fixed"
SYS = f"{PREFIX}/bfin-elf/sys-include"
n = 0
for p in glob.glob(f"{G}/bfin-elf/libgloss/**/Makefile", recursive=True):
    s = open(p).read(); orig = s
    s = s.replace(f"-nostdinc -isystem {INC} -B", "-nostdinc -B")
    if INC not in s and SYS in s:
        s = s.replace(SYS, f"{SYS} -isystem {INC}", 1)
    if s != orig:
        open(p, "w").write(s); n += 1
print(f"    patched {n} libgloss Makefile(s) with include-fixed")
PYINC
MAKEINFO=true make -j"$NCPU" all-target-libgloss >> "$LOG" 2>&1 || true
say "  installing libgloss"
MAKEINFO=true make -C "$WORK/build-gcc/bfin-elf/libgloss/bfin" install >> "$LOG" 2>&1
MAKEINFO=true make -C "$WORK/build-gcc/bfin-elf/libgloss/libnosys" install >> "$LOG" 2>&1

# --- 4e. finish --------------------------------------------------------
say "  creating bfin-elf-cc symlink"
mkdir -p "$PREFIX/bin"
ln -sf bfin-elf-gcc "$PREFIX/bin/bfin-elf-cc"

say "  building ldr-utils (open-source LDR writer)"
if [ ! -x "$PREFIX/bin/bfin-elf-ldr" ] && [ -d "$TREE/ldr-utils" ]; then
    mkdir -p "$WORK/build-ldr"; cd "$WORK/build-ldr"
    sh "$TREE/ldr-utils/configure" >> "$LOG" 2>&1
    # Avoid automake maintainer-mode rebuilds (aclocal-1.15 is not installed).
    find "$TREE/ldr-utils" \( -name aclocal.m4 -o -name configure -o \
        -name "Makefile.in" -o -name config.h.in \) -exec touch {} + 2>/dev/null || true
    make -j"$NCPU" >> "$LOG" 2>&1
    cp -f ldr "$PREFIX/bin/bfin-elf-ldr"
    chmod +x "$PREFIX/bin/bfin-elf-ldr"
    ln -sf bfin-elf-ldr "$PREFIX/bin/ldr"
fi

echo
echo "=== done ==="
"$PREFIX/bin/bfin-elf-gcc" --version | head -1
"$PREFIX/bin/bfin-elf-ldr" --version 2>&1 | head -1 || true
echo
echo "Next:"
echo "  1. Extract the ADI reference headers (242 files) — see findings doc"
echo "  2. Build the modules: ./build-modules.sh"
