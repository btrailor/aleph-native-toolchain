#!/bin/bash
# Native arm64 macOS build of the AVR32 GNU toolchain, byte-reproducing
# Atmel/Microchip "AVR 32 bit GNU Toolchain 3.4.3.820".
#
# This is a native port of the recipe in
#   https://github.com/lmorrisonnautel/avr32-gnu-toolchain
# (scripts/build-toolchain.sh), which is the published recipe that recreates
# the exact 3.4.3.820 release. That recipe builds on Debian 8 (Jessie);
# this script builds the same sources with the same flags on macOS/arm64.
#
# Difference from the Debian original: the host support libraries GMP/MPFR/MPC
# are taken from Homebrew instead of being built from source, and the
# toolchain is linked dynamically against them rather than statically.
#
# Verified: produces aleph-bees.hex byte-identical to the aleph-builder
# Docker reference (SHA-256 008854dc4027bf863cdc15ff131e42009ed0d09679e693253b224b9e1d419acd).

set -euo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
WORK="${1:-$SCRIPT_DIR/work-343820}"
PREFIX="${2:-$SCRIPT_DIR/avr32-tools-343820}"
DL="${DL_CACHE:-$SCRIPT_DIR/downloads}"
NPROC="${PROCS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

TARGET=avr32
PKGVERSION="AVR_32_bit_GNU_Toolchain_3.4.3_820"
BUGURL="http://www.atmel.com/avr"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "error: this recipe targets macOS" >&2
  exit 1
fi

if [ -n "${BREW_PREFIX:-}" ]; then
  BREW_PREFIX="${BREW_PREFIX}"
elif command -v brew >/dev/null 2>&1; then
  BREW_PREFIX="$(brew --prefix)"
elif [ "$(uname -m)" = "arm64" ]; then
  BREW_PREFIX="/opt/homebrew"
else
  BREW_PREFIX="/usr/local"
fi
HOSTDEPS="${BREW_PREFIX}"
AUTOTOOLS="$WORK/autotools"

echo "host: $(uname -s)/$(uname -m)  nproc=$NPROC"
echo "work: $WORK"
echo "prefix: $PREFIX"
echo "host deps (gmp/mpfr/mpc): $HOSTDEPS"

stage() { echo; echo "======== $* ========"; }

extract() {
  local archive="$1"
  case "$archive" in
    *.tar.bz2|*.tar.gz|*.tar.xz|*.tgz) tar -xf "${archive}" ;;
    *.zip) unzip -q "${archive}" ;;
    *) echo "unknown archive ${archive}" >&2; exit 1 ;;
  esac
}

# Mirror of the upstream recipe: strip level is taken from the patch header.
apply_patches() {
  local dir="$1" patchdir="$2" patch level header
  shopt -s nullglob
  local patches=( "${patchdir}"/*.patch )
  shopt -u nullglob
  if [[ ${#patches[@]} -eq 0 ]]; then
    echo "no patches in ${patchdir}" >&2
    exit 1
  fi
  for patch in "${patches[@]}"; do
    header="$(grep -m1 '^+++ ' "${patch}" || true)"
    case "${header}" in
      "+++ b/"*) level=1 ;;
      *) level=0 ;;
    esac
    echo "  $(basename "${patch}") (-p${level})"
    patch -d "${dir}" -p"${level}" --forward --batch -i "${patch}"
  done
}

# The Atmel patch tree, unpacked from the recovered avr32-patches.tar.gz.
PATCH_TREE="${WORK}/avr32-patches"

stage "Unpack sources"
rm -rf "${WORK}" "${PREFIX}"
mkdir -p "${WORK}" "${PREFIX}" "${WORK}/src"
cd "${WORK}/src"
for f in gcc-4.4.7.tar.bz2 binutils-2.23.1.tar.bz2 newlib-1.16.0.tar.gz \
         autoconf-2.64.tar.gz automake-1.11.1.tar.gz \
         avr32-patches.tar.gz avr32-headers-6.2.0.742.zip; do
  if [ ! -f "${DL}/${f}" ]; then
    echo "error: missing ${DL}/${f}" >&2
    exit 1
  fi
  /bin/cp -f "${DL}/${f}" .
done

# The Atmel patch set is the single most important input; verify it.
PATCH_MD5="$(md5 -q avr32-patches.tar.gz)"
if [ "${PATCH_MD5}" != "99b2f4497d264c9200538bb1229fdef9" ]; then
  echo "error: avr32-patches.tar.gz MD5 mismatch (got ${PATCH_MD5})" >&2
  exit 1
fi
echo "avr32-patches.tar.gz MD5 ${PATCH_MD5} (OK)"

extract "${WORK}/src/avr32-patches.tar.gz"
# The tarball unpacks to avr32-patches/{gcc,binutils,newlib}.
PATCHES="${WORK}/src/avr32-patches"
if [[ ! -d "${PATCHES}/gcc" || ! -d "${PATCHES}/binutils" || ! -d "${PATCHES}/newlib" ]]; then
  echo "AVR32 patch tree not found at ${PATCHES}" >&2
  exit 1
fi

stage "Autotools ${NPROC} jobs"
mkdir -p "${AUTOTOOLS}"
cd "${WORK}"
export PATH="${AUTOTOOLS}/bin:${PREFIX}/bin:${PATH}"
extract "${WORK}/src/autoconf-2.64.tar.gz"
( cd autoconf-2.64 && ./configure --prefix="${AUTOTOOLS}" && make -j"${NPROC}" && make install )
rm -rf autoconf-2.64
hash -r
# autoconf must be on PATH before automake's own configure runs.
export PATH="${AUTOTOOLS}/bin:${PATH}"
autoconf --version | head -1
extract "${WORK}/src/automake-1.11.1.tar.gz"
( cd automake-1.11.1 && ./configure --prefix="${AUTOTOOLS}" && make -j"${NPROC}" && make install )
rm -rf automake-1.11.1
hash -r
export PATH="${AUTOTOOLS}/bin:${PREFIX}/bin:${PATH}"
autoconf --version | head -1
automake --version | head -1

BUILD="${BUILD:-}"
if [ -z "${BUILD}" ]; then
  # The 2013 config.guess in binutils 2.23.1 does not know arm64-apple-darwin,
  # so use the current one from the download cache when available.
  if [ -x "${DL}/config.guess" ]; then
    BUILD="$(sh "${DL}/config.guess")"
  else
    BUILD="$(sh "${WORK}/src/binutils-2.23.1/config.guess" 2>/dev/null || echo "aarch64-apple-darwin")"
  fi
fi
echo "build/host tuple: ${BUILD}"

# The 2013 config.guess/config.sub shipped with binutils 2.23.1 and gcc 4.4.7
# do not know arm64/aarch64-apple-darwin. Install current copies from the
# download cache so configure can identify the host.
install_config_scripts() {
  local tree="$1"
  [ -d "${tree}" ] || return 0
  if [ -x "${DL}/config.guess" ] && [ -x "${DL}/config.sub" ]; then
    /bin/cp -f "${DL}/config.guess" "${tree}/config.guess"
    /bin/cp -f "${DL}/config.sub"   "${tree}/config.sub"
    chmod +x "${tree}/config.guess" "${tree}/config.sub"
  fi
}

stage "Binutils"
cd "${WORK}"
extract "${WORK}/src/binutils-2.23.1.tar.bz2"
install_config_scripts "${WORK}/binutils-2.23.1"
apply_patches "${WORK}/binutils-2.23.1" "${PATCHES}/binutils"
( cd binutils-2.23.1
  # BSD sed needs an explicit backup suffix for -i.
  sed -i.bak 's/AC_PREREQ(2.64)/AC_PREREQ(2.63)/g' configure.ac && rm -f configure.ac.bak
  sed -i.bak 's/AC_PREREQ(2.64)/AC_PREREQ(2.63)/g' libiberty/configure.ac && rm -f libiberty/configure.ac.bak
  sed -i.bak 's/m4_fatal(\[Please use exactly Autoconf \]/m4_errprintn([Please use exactly Autoconf ]/g' config/override.m4 && rm -f config/override.m4.bak
  autoconf
  for d in bfd opcodes binutils ld gas gprof; do ( cd "${d}" && autoreconf -f ); done
  # Keep pregenerated bison/flex output; modern bison rejects these grammars.
  find . \( -name '*.c' -o -name '*.h' \) -exec touch {} +
)

mkdir build-binutils
( cd build-binutils
  CFLAGS="-Os -g0" "${WORK}/binutils-2.23.1/configure" \
      --target="${TARGET}" \
      --build="${BUILD}" \
      --host="${BUILD}" \
      --prefix="${PREFIX}" \
      --disable-nls \
      --disable-werror \
      --with-pkgversion="${PKGVERSION}" \
      --with-bugurl="${BUGURL}"
  make all-bfd TARGET-bfd=headers MAKEINFO=true
  rm -f bfd/Makefile
  make configure-host MAKEINFO=true
  make -j"${NPROC}" MAKEINFO=true
  make install MAKEINFO=true
)
rm -rf build-binutils binutils-2.23.1
hash -r

stage "GCC sources"
cd "${WORK}"
extract "${WORK}/src/gcc-4.4.7.tar.bz2"
install_config_scripts "${WORK}/gcc-4.4.7"
apply_patches "${WORK}/gcc-4.4.7" "${PATCHES}/gcc"
( cd gcc-4.4.7
  sed -i.bak 's/m4_copy(\[AC_PREREQ\]/m4_copy_force([AC_PREREQ]/g' config/override.m4 && rm -f config/override.m4.bak
  sed -i.bak 's/m4_copy(\[_AC_PREREQ\]/m4_copy_force([_AC_PREREQ]/g' config/override.m4 && rm -f config/override.m4.bak
  sed -i.bak 's/m4_fatal(\[Please use exactly Autoconf \]/m4_errprintn([Please use exactly Autoconf ]/g' config/override.m4 && rm -f config/override.m4.bak

  # GCC 4.4.7's libiberty predates C99 implicit-declaration rules and does not
  # compile with a modern clang. Add the missing declarations.
  if ! grep -q '#include <stdlib.h>' libiberty/regex.c; then
    perl -0pi -e 's|#include <ansidecl.h>\n|#include <ansidecl.h>\n#include <stdlib.h>\n|' libiberty/regex.c
  fi
  perl -0pi -e 's{\n#\s*if defined STDC_HEADERS \|\| defined _LIBC\n#\s*include <stdlib\.h>\n#\s*else\nchar \*malloc \(\);\nchar \*realloc \(\);\n#\s*endif\n}{\n}g' libiberty/regex.c
  if grep -q 'char \*malloc ();' libiberty/regex.c || grep -q 'char \*realloc ();' libiberty/regex.c; then
    echo "failed to patch legacy allocator declarations in libiberty/regex.c" >&2
    exit 1
  fi
  if ! grep -q '^#include <string.h>' libiberty/md5.c; then
    perl -0pi -e 's|#include <sys/types.h>\n|#include <sys/types.h>\n#include <string.h>\n|' libiberty/md5.c
  fi
  perl -0pi -e 's|# include <stdlib.h>\n# include <string.h>\n|# include <stdlib.h>\n|' libiberty/md5.c

  # GCC 4.4.7's config.host has no case for arm64/aarch64-apple-darwin, so
  # host_hooks is never emitted and the link of cc1 fails with
  # "Undefined symbols: _host_hooks". Route aarch64-apple through the
  # i386/x-darwin host hooks, which are what arm64 uses in practice.
  # (Same fix as cozycactus/avr32-toolchain-macos-arm64's source build.)
  if ! grep -q 'aarch64.*darwin' gcc/config.host; then
    perl -0pi -e 's#  powerpc-\*-beos\*\)\n#  arm*-*-darwin* | aarch64*-*-darwin*)\n    out_host_hook_obj="\${out_host_hook_obj} host-i386-darwin.o"\n    host_xmake_file="\${host_xmake_file} i386/x-darwin"\n    ;;\n  powerpc-*-beos*)\n#' gcc/config.host
  fi
  if ! grep -q 'aarch64.*darwin' gcc/config.host; then
    echo "failed to add aarch64-apple-darwin case to gcc/config.host" >&2
    exit 1
  fi

  # The AVR32 backend has three type errors that a modern clang treats as
  # hard errors (it makes -Wint-conversion an error by default):
  #   1. has_attribute_p() is declared 'bool' but returns NULL_TREE.
  #   2. next_insn_emits_cmp() returns 'rtx' but returns TRUE/FALSE.
  #   3. The prototype in avr32-protos.h disagrees with the definition.
  # (Same fixes as cozycactus/avr32-toolchain-macos-arm64's source build.)
  perl -0pi -e 's|return \(lookup_attribute \(name, DECL_ATTRIBUTES\(decl\)\) != NULL_TREE\);\n    }\n  return NULL_TREE;\s*|return (lookup_attribute (name, DECL_ATTRIBUTES(decl)) != NULL_TREE);\n    }\n  return false;|' gcc/config/avr32/avr32.c
  perl -0pi -e 's|rtx\nnext_insn_emits_cmp \(rtx cur_insn\)|int\nnext_insn_emits_cmp (rtx cur_insn)|' gcc/config/avr32/avr32.c
  perl -0pi -e 's|int\nnext_insn_emits_cmp \(rtx cur_insn\)\n\{\n  rtx next_insn = next_nonnote_insn \(cur_insn\);\n  rtx cond = NULL_RTX;\n|int\nnext_insn_emits_cmp (rtx cur_insn)\n{\n  rtx next_insn = next_nonnote_insn (cur_insn);\n|' gcc/config/avr32/avr32.c
  perl -0pi -e 's|rtx next_insn_emits_cmp \(rtx cur_insn\);|int next_insn_emits_cmp (rtx cur_insn);|' gcc/config/avr32/avr32-protos.h
  if grep -q 'return NULL_TREE;' gcc/config/avr32/avr32.c && grep -q 'has_attribute_p' gcc/config/avr32/avr32.c; then
    echo "warning: has_attribute_p return type fix may not have applied" >&2
  fi

  # The AVR32 backend trips clang's default-on -Wint-conversion in a couple of
  # places. The source fixes above handle the real type errors; suppress the
  # warning class for this one host-built file. Using the per-file `-warn`
  # mechanism keeps the flag out of TARGET compiles, where GCC 4.4.7's cc1
  # does not know the option and would fail with
  # "cc1: error: -Werror=...: No option -Wincompatible-function-pointer-types".
  # GCC_WARN_CFLAGS = $(LOOSE_WARN) $($(@D)-warn) ... so the key for
  # config/avr32/avr32.c is "config/avr32-warn".
  if ! grep -q '^config/avr32-warn' gcc/Makefile.in; then
    perl -0pi -e 's{(# dfp\.c contains many alias violations\ndfp\.o-warn = -fno-strict-aliasing\n)}{$1# The AVR32 backend trips clang-only warnings; keep them non-fatal.\nconfig/avr32-warn = -Wno-error -Wno-int-conversion\n}' gcc/Makefile.in
  fi
  if ! grep -q '^config/avr32-warn' gcc/Makefile.in; then
    echo "failed to add config/avr32-warn to gcc/Makefile.in" >&2
    exit 1
  fi

  # The AVR32 machine description (gcc/config/avr32/avr32.md) generates
  # insn-gen function pointers whose prototype does not match modern clang,
  # and clang treats the mismatch as an error.
  #
  # The suppression goes into ALL_CFLAGS (the HOST compiler build rule) and
  # NOT into WARN_CFLAGS or LOOSE_WARN: FLAGS_TO_PASS exports WARN_CFLAGS as
  # CFLAGS into libgcc, where it would reach TARGET compiles and GCC 4.4.7's
  # cc1 would reject the unknown option:
  #   cc1: error: -Werror=incompatible-function-pointer-types:
  #         No option -Wincompatible-function-pointer-types
  if ! grep -q 'insn-gen' gcc/Makefile.in; then
    python3 - "$PWD/gcc/Makefile.in" <<'PYEOF'
import sys
path = sys.argv[1]
with open(path) as fh:
    text = fh.read()
old = "$(COVERAGE_FLAGS) $(WARN_CFLAGS) @DEFS@"
new = ("$(COVERAGE_FLAGS) $(WARN_CFLAGS) "
       "-Wno-error=incompatible-function-pointer-types @DEFS@")
if old not in text:
    sys.exit("ALL_CFLAGS pattern not found in gcc/Makefile.in")
text = text.replace(old, new, 1)
text = text.replace(
    new + "\n",
    new + "\n"
    "# The AVR32 machine description generates insn-gen function pointers whose\n"
    "# prototype does not match modern clang; keep that warning non-fatal.\n",
    1)
with open(path, "w") as fh:
    fh.write(text)
PYEOF
  fi
  if ! grep -q 'insn-gen' gcc/Makefile.in; then
    echo "failed to add the insn-gen warning suppression to gcc/Makefile.in" >&2
    exit 1
  fi

  # Apple Silicon uses a 16 KB page size, but GCC 4.4.7's host-darwin.c
  # hard-codes a 4 KB alignment for the PCH address space and then asserts
  # that the space is page-aligned. On arm64 the assert fires:
  #   internal compiler error: in darwin_gt_pch_use_address,
  #   at config/host-darwin.c:52
  # Fix: align the PCH address space to 16 KB and turn the assert into a
  # graceful return. (Same fix as cozycactus/avr32-toolchain-macos-arm64.)
  perl -0pi -e 's|aligned \(4096\)|aligned (16384)|' gcc/config/host-darwin.c
  perl -0pi -e 's{  gcc_assert \(\(size_t\)pch_address_space % pagesize == 0\n\t      && sizeof \(pch_address_space\) % pagesize == 0\);\n}{  if ((size_t) pch_address_space % pagesize != 0\n      || sizeof (pch_address_space) % pagesize != 0)\n    return 0;\n}' gcc/config/host-darwin.c
  if grep -q 'aligned (4096)' gcc/config/host-darwin.c; then
    echo "failed to fix PCH alignment in gcc/config/host-darwin.c" >&2
    exit 1
  fi

  # GCC 4.4.7's toplev.h declares floor_log2/exact_log2 as `extern inline`,
  # which C99 does not allow to be redefined, and toplev.c then redefines them.
  # Apply the upstream fix (identical to denravonska/avr32-toolchain's
  # patches/gcc/01-gcc-floor_log2-error.patch): make the inline versions
  # `static inline` and stop compiling the out-of-line copies.
  perl -0pi -e 's/extern inline int\n(floor_log2|exact_log2)/static inline int\n$1/g' gcc/toplev.h
  perl -0pi -e 's{/\* Return log2, or -1 if not exact\.  \*/\nextern int exact_log2[^\n]*\n\n/\* Return floor of log2, with -1 for zero\.  \*/\nextern int floor_log2[^\n]*\n\n}{}s' gcc/toplev.h
  perl -0pi -e 's/#if GCC_VERSION < 3004 \|\| !defined \(__cplusplus\)/#if GCC_VERSION < 3004/' gcc/toplev.c
  if grep -q 'extern inline int' gcc/toplev.h || grep -q 'extern int exact_log2' gcc/toplev.h || grep -q 'extern int floor_log2' gcc/toplev.h; then
    echo "failed to convert floor_log2/exact_log2 in gcc/toplev.h" >&2
    exit 1
  fi
  if grep -qE '^#if GCC_VERSION < 3004 \|\| !defined \(__cplusplus\)' gcc/toplev.c; then
    echo "failed to patch floor_log2/exact_log2 guard in gcc/toplev.c" >&2
    exit 1
  fi

  autoconf
)


gmp_flags=(
  --with-gmp="${HOSTDEPS}"
  --with-mpfr="${HOSTDEPS}"
  --with-mpc="${HOSTDEPS}"
  --with-mpfr-include="${HOSTDEPS}/include"
  --with-mpfr-lib="${HOSTDEPS}/lib"
)

stage "Bootstrap GCC (C, no headers)"
mkdir build-gcc-bootstrap
( cd build-gcc-bootstrap
  CFLAGS="-Os -g0" "${WORK}/gcc-4.4.7/configure" \
      --target="${TARGET}" \
      --build="${BUILD}" \
      --host="${BUILD}" \
      --prefix="${PREFIX}" \
      --disable-libssp \
      --disable-shared \
      --disable-threads \
      --disable-nls \
      --disable-libstdcxx-pch \
      --without-headers \
      --enable-languages=c \
      --with-pkgversion="${PKGVERSION}" \
      --with-bugurl="${BUGURL}" \
      --disable-werror-always \
      "${gmp_flags[@]}"
  make -j"${NPROC}" MAKEINFO=true
  make install MAKEINFO=true
)
rm -rf build-gcc-bootstrap
hash -r
command -v avr32-gcc

stage "Newlib"
cd "${WORK}"
extract "${WORK}/src/newlib-1.16.0.tar.gz"
install_config_scripts "${WORK}/newlib-1.16.0"
apply_patches "${WORK}/newlib-1.16.0" "${PATCHES}/newlib"
( cd newlib-1.16.0
  # newlib's makedoc.c also predates C99 implicit-declaration rules.
  if ! grep -q '#include <string.h>' newlib/doc/makedoc.c; then
    perl -0pi -e 's|#include <ctype.h>\n|#include <ctype.h>\n#include <string.h>\n|' newlib/doc/makedoc.c
  fi
  perl -0pi -e 's|(?<!unsigned int\n)DEFUN\(copy_past_newline,|unsigned int\nDEFUN(copy_past_newline,|' newlib/doc/makedoc.c
  perl -0pi -e 's|add_to_definition\s*\(\s*ptr\s*,\s*atol\s*\(\s*word\s*\)\s*\);|add_to_definition(ptr, (stinst_type) atol(word));|g' newlib/doc/makedoc.c
  perl -0pi -e 's|add_to_definition\s*\(\s*ptr\s*,\s*lookup_word\s*\(\s*word\s*\)\s*\);|add_to_definition(ptr, (stinst_type) lookup_word(word));|g' newlib/doc/makedoc.c
  for i in newlib/libc/machine/avr32 newlib/libc/machine newlib/libc/sys/avr32 newlib/libc/sys; do
    if [[ ! -d "${i}" ]]; then continue; fi
    ( cd "${i}" && aclocal -I ../.. -I ../../.. -I ../../../.. && autoconf && automake --cygnus Makefile )
  done
)
mkdir build-newlib
( cd build-newlib
  "${WORK}/newlib-1.16.0/configure" \
      --target="${TARGET}" \
      --build="${BUILD}" \
      --host="${BUILD}" \
      --prefix="${PREFIX}" \
      --enable-newlib-io-long-long \
      --enable-newlib-io-long-double \
      --enable-newlib-io-pos-args \
      --enable-newlib-reent-small \
      --enable-target-optspace
  make -j"${NPROC}" MAKEINFO=true
  make install MAKEINFO=true
)
rm -rf build-newlib newlib-1.16.0
hash -r

stage "Final GCC (C and C++)"
mkdir build-gcc
( cd build-gcc
  CFLAGS="-Os -g0" "${WORK}/gcc-4.4.7/configure" \
      --target="${TARGET}" \
      --build="${BUILD}" \
      --host="${BUILD}" \
      --prefix="${PREFIX}" \
      --enable-languages=c,c++ \
      --disable-nls \
      --disable-libssp \
      --disable-libstdcxx-pch \
      --with-dwarf2 \
      --enable-version-specific-runtime-libs \
      --disable-shared \
      --with-newlib \
      --enable-__cxa_atexit \
      --with-pkgversion="${PKGVERSION}" \
      --with-bugurl="${BUGURL}" \
      --disable-werror-always \
      "${gmp_flags[@]}"
  make -j"${NPROC}" MAKEINFO=true
  make install MAKEINFO=true
)
rm -rf build-gcc gcc-4.4.7
hash -r

stage "Device headers"
cd "${WORK}"
mkdir headers
unzip -q "${WORK}/src/avr32-headers-6.2.0.742.zip" -d headers
header_src="$(find headers -type d -name avr32 -print -quit)"
if [[ -z "${header_src}" ]]; then
  echo "device header package has no avr32 directory" >&2
  exit 1
fi
mkdir -p "${PREFIX}/${TARGET}/include/avr32"
cp -a "${header_src}/." "${PREFIX}/${TARGET}/include/avr32/"

stage "Prune"
rm -rf "${PREFIX}/share"
find "${PREFIX}" -name '*.la' -delete

cat > "${PREFIX}/NOTICE" <<EOF
Bare-metal AVR32 UC3 toolchain (native arm64 macOS build).
Package version: ${PKGVERSION}
Target: ${TARGET}
Components: GCC 4.4.7, Binutils 2.23.1, Newlib 1.16.0, device headers 6.2.0.742.
Recipe derived from https://github.com/lmorrisonnautel/avr32-gnu-toolchain
Host support libraries GMP/MPFR/MPC come from ${HOSTDEPS}.
EOF

stage "Smoke test"
"${PREFIX}/bin/avr32-gcc" --version | head -n 1
printf 'int main(void){return 0;}\n' | "${PREFIX}/bin/avr32-gcc" -mpart=uc3a0512 -x c -o "${WORK}/smoke.elf" -
"${PREFIX}/bin/avr32-objdump" -f "${WORK}/smoke.elf"

echo
echo "SUCCESS: AVR32 toolchain 3.4.3.820 built natively at ${PREFIX}"
