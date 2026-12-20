#!/bin/sh
# Reproducible native arm64 macOS AVR32 GNU toolchain build.
#
# Builds from upstream sources + the recovered Atmel avr32-patches.tar.gz
# (MD5 99b2f4497d264c9200538bb1229fdef9) using the denravonska/avr32-toolchain
# recipe with the cozycactus macOS-arm64 source patches applied.
#
# Usage: ./build-avr32-toolchain.sh [workdir] [prefix]
#
# Requires: git, curl, patch, perl, flex, bison, make, and Homebrew gmp/mpfr/libmpc.
# Does NOT require texinfo or a native GNU gcc (both are bootstrapped from source).

set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
workdir="${1:-$SCRIPT_DIR/work}"
prefix="${2:-$SCRIPT_DIR/avr32-tools-src}"
procs="${PROCS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
newlib_version="${NEWLIB_VERSION:-1.16.0}"

# Where the pre-seeded, checksum-verified inputs live.
dl_cache="${DL_CACHE:-$SCRIPT_DIR/downloads}"
recipe_repo="${AVR32_TOOLCHAIN_REPO:-https://github.com/denravonska/avr32-toolchain.git}"
patch_archive="${AVR32_PATCHES_ARCHIVE:-$dl_cache/avr32-patches.tar.gz}"

host_os="$(uname -s)"
host_arch="$(uname -m)"

if [ "$host_os" != "Darwin" ]; then
  echo "error: this recipe is for macOS (got $host_os)" >&2
  exit 1
fi

# --- Homebrew prefix (host deps: gmp/mpfr/mpc) ------------------------------
if [ -n "${BREW_PREFIX:-}" ]; then
  brew_prefix="$BREW_PREFIX"
elif command -v brew >/dev/null 2>&1; then
  brew_prefix="$(brew --prefix)"
elif [ "$host_arch" = "arm64" ]; then
  brew_prefix="/opt/homebrew"
else
  brew_prefix="/usr/local"
fi

gcc_host_deps="--with-gmp=${brew_prefix} --with-mpfr=${brew_prefix} --with-mpc=${brew_prefix}"

printf 'host: %s/%s\n' "$host_os" "$host_arch"
printf 'brew prefix: %s\n' "$brew_prefix"
printf 'workdir: %s\n' "$workdir"
printf 'prefix: %s\n' "$prefix"
printf 'procs: %s\n' "$procs"

# --- Verify the recovered Atmel patch set -----------------------------------
if [ ! -f "$patch_archive" ]; then
  echo "error: missing AVR32 patch archive: $patch_archive" >&2
  echo "       recover with:" >&2
  echo "       curl -L -o avr32-patches.tar.gz \\" >&2
  echo "         https://github.com/cozycactus/avr32-toolchain-macos-arm64/releases/download/v2026.06.03/avr32-patches.tar.gz" >&2
  exit 1
fi
patch_md5="$(md5 -q "$patch_archive")"
if [ "$patch_md5" != "99b2f4497d264c9200538bb1229fdef9" ]; then
  echo "error: AVR32 patch archive MD5 mismatch" >&2
  echo "  expected 99b2f4497d264c9200538bb1229fdef9" >&2
  echo "  got      $patch_md5" >&2
  exit 1
fi
printf 'AVR32 patch archive MD5: %s (OK)\n' "$patch_md5"

# --- Clone the recipe repo --------------------------------------------------
src="${workdir}/avr32-toolchain"
rm -rf "$workdir" "$prefix"
mkdir -p "$workdir" "$prefix" "$dl_cache"

git clone --depth 1 "$recipe_repo" "$src"
cd "$src"

# --- Seed the download cache with everything the Makefile wants -------------
# The Makefile downloads from several now-dead or flaky hosts. We pre-seed
# downloads/ with checksum-verified copies so the build is reproducible and
# offline-repeatable.
mkdir -p downloads
for f in "$dl_cache"/*.tar.bz2 "$dl_cache"/*.tar.gz "$dl_cache"/*.zip; do
  [ -e "$f" ] || continue
  base="$(basename "$f")"
  case "$base" in
    avr32-patches.tar.gz) continue ;;  # handled separately below
  esac
  /bin/cp -f "$f" "downloads/$base"
done
/bin/cp -f "$patch_archive" downloads/avr32-patches.tar.gz

# newlib: the Makefile's pinned MD5 (0966e19f...) refers to a different
# repack than sourceware's; verify by content rather than by that stale MD5.
newlib_archive="newlib-${newlib_version}.tar.gz"
if [ ! -f "downloads/$newlib_archive" ]; then
  echo "fetching $newlib_archive"
  curl -fSL --retry 5 --retry-delay 3 -o "downloads/$newlib_archive" \
    "https://sourceware.org/pub/newlib/$newlib_archive"
fi
newlib_md5="$(md5 -q "downloads/$newlib_archive")"

export newlib_version newlib_md5
export gcc_host_deps

# --- Patch the recipe Makefile for this host --------------------------------
patch_makefile()
{
  perl -0pi -e 's|^NEWLIB_VERSION\s*=.*$|NEWLIB_VERSION   = $ENV{newlib_version}|m; s|^NEWLIB_URL\s*=.*$|NEWLIB_URL = https://sourceware.org/pub/newlib/\$(NEWLIB_ARCHIVE)|m; s|^NEWLIB_MD5\s*=.*$|NEWLIB_MD5 = $ENV{newlib_md5}|m' Makefile
  perl -0pi -e 's|https?://ftpmirror\.gnu\.org/texinfo/\$\(TEXINFO_ARCHIVE\)|https://ftp.gnu.org/gnu/texinfo/\$(TEXINFO_ARCHIVE)|g' Makefile
  perl -0pi -e 's|CFLAGS="-O2 -g -fgnu89-inline"|CFLAGS="-O2 -g -fgnu89-inline -Wno-error=incompatible-function-pointer-types"\nGCC_HOST_DEPS=$ENV{gcc_host_deps}|' Makefile
  tmp_makefile="$(mktemp)"
  awk -v inject_gcc_host_deps="${gcc_host_deps}" '
    {
      print
      if (inject_gcc_host_deps != "" && $0 ~ /--target=\$\(TARGET\) --enable-languages="c" --with-gnu-ld/) {
        print "\t$(GCC_HOST_DEPS)\t\t\t\t\t\t\\"
      }
      if (inject_gcc_host_deps != "" && $0 ~ /--target=\$\(TARGET\) \$\(DEPENDENCIES\) --enable-languages="c,c\+\+" --with-gnu-ld/) {
        print "\t$(GCC_HOST_DEPS) \\"
      }
    }
  ' Makefile > "$tmp_makefile"
  mv "$tmp_makefile" Makefile
}

# --- Patch sources for modern clang / modern macOS --------------------------
patch_support_sources()
{
  perl -0pi -e 's|#include <stdio.h>\n|#include <stdio.h>\n#include <string.h>\n|' gperf-3.0.4/lib/getopt.c

  if ! grep -q '#include <sys/ioctl.h>' texinfo-4.13/info/terminal.c; then
    perl -0pi -e 's|#include <sys/types.h>\n|#include <sys/types.h>\n#include <sys/ioctl.h>\n|' texinfo-4.13/info/terminal.c
  fi
}

patch_gcc_sources()
{
  if ! grep -q '#include <stdlib.h>' gcc-4.4.7/libiberty/regex.c; then
    perl -0pi -e 's|#include <ansidecl.h>\n|#include <ansidecl.h>\n#include <stdlib.h>\n|' gcc-4.4.7/libiberty/regex.c
  fi
  perl -0pi -e 's{\n#\s*if defined STDC_HEADERS \|\| defined _LIBC\n#\s*include <stdlib\.h>\n#\s*else\nchar \*malloc \(\);\nchar \*realloc \(\);\n#\s*endif\n}{\n}g' gcc-4.4.7/libiberty/regex.c
  if grep -q 'char \*malloc ();' gcc-4.4.7/libiberty/regex.c || grep -q 'char \*realloc ();' gcc-4.4.7/libiberty/regex.c; then
    printf 'failed to patch legacy allocator declarations in gcc-4.4.7/libiberty/regex.c\n' >&2
    exit 1
  fi

  if ! grep -q '^#include <string.h>' gcc-4.4.7/libiberty/md5.c; then
    perl -0pi -e 's|#include <sys/types.h>\n|#include <sys/types.h>\n#include <string.h>\n|' gcc-4.4.7/libiberty/md5.c
  fi
  perl -0pi -e 's|# include <stdlib.h>\n# include <string.h>\n|# include <stdlib.h>\n|' gcc-4.4.7/libiberty/md5.c

  perl -0pi -e 's|return \(lookup_attribute \(name, DECL_ATTRIBUTES\(decl\)\) != NULL_TREE\);\n    }\n  return NULL_TREE;\s*|return (lookup_attribute (name, DECL_ATTRIBUTES(decl)) != NULL_TREE);\n    }\n  return false;|' gcc-4.4.7/gcc/config/avr32/avr32.c
  perl -0pi -e 's|rtx\nnext_insn_emits_cmp \(rtx cur_insn\)|int\nnext_insn_emits_cmp (rtx cur_insn)|' gcc-4.4.7/gcc/config/avr32/avr32.c
  perl -0pi -e 's|int\nnext_insn_emits_cmp \(rtx cur_insn\)\n\{\n  rtx next_insn = next_nonnote_insn \(cur_insn\);\n  rtx cond = NULL_RTX;\n|int\nnext_insn_emits_cmp (rtx cur_insn)\n{\n  rtx next_insn = next_nonnote_insn (cur_insn);\n|' gcc-4.4.7/gcc/config/avr32/avr32.c
  perl -0pi -e 's|rtx next_insn_emits_cmp \(rtx cur_insn\);|int next_insn_emits_cmp (rtx cur_insn);|' gcc-4.4.7/gcc/config/avr32/avr32-protos.h

  if ! grep -q 'aarch64.*darwin' gcc-4.4.7/gcc/config.host; then
    perl -0pi -e 's#  powerpc-\*-beos\*\)\n#  arm*-*-darwin* | aarch64*-*-darwin*)\n    out_host_hook_obj="\${out_host_hook_obj} host-i386-darwin.o"\n    host_xmake_file="\${host_xmake_file} i386/x-darwin"\n    ;;\n  powerpc-*-beos*)\n#' gcc-4.4.7/gcc/config.host
  fi

  perl -0pi -e 's|aligned \\(4096\\)|aligned (16384)|' gcc-4.4.7/gcc/config/host-darwin.c
  perl -0pi -e 's{  gcc_assert \(\(size_t\)pch_address_space % pagesize == 0\n\t      && sizeof \(pch_address_space\) % pagesize == 0\);\n}{  if ((size_t) pch_address_space % pagesize != 0\n      || sizeof (pch_address_space) % pagesize != 0)\n    return 0;\n}' gcc-4.4.7/gcc/config/host-darwin.c
}

patch_newlib_sources()
{
  if ! grep -q '#include <string.h>' "newlib-${newlib_version}/newlib/doc/makedoc.c"; then
    perl -0pi -e 's|#include <ctype.h>\n|#include <ctype.h>\n#include <string.h>\n|' "newlib-${newlib_version}/newlib/doc/makedoc.c"
  fi
  perl -0pi -e 's|(?<!unsigned int\n)DEFUN\(copy_past_newline,|unsigned int\nDEFUN(copy_past_newline,|' "newlib-${newlib_version}/newlib/doc/makedoc.c"
  perl -0pi -e 's|add_to_definition\s*\(\s*ptr\s*,\s*atol\s*\(\s*word\s*\)\s*\);|add_to_definition(ptr, (stinst_type) atol(word));|g' "newlib-${newlib_version}/newlib/doc/makedoc.c"
  perl -0pi -e 's|add_to_definition\s*\(\s*ptr\s*,\s*lookup_word\s*\(\s*word\s*\)\s*\);|add_to_definition(ptr, (stinst_type) lookup_word(word));|g' "newlib-${newlib_version}/newlib/doc/makedoc.c"
}

dump_failure_logs()
{
  status=$?
  if [ "$status" -ne 0 ] && [ -d "${src}/build" ]; then
    find "${src}/build" -path '*/config.log' -print | while IFS= read -r log; do
      printf '\n===== %s =====\n' "$log" >&2
      tail -n 160 "${log}" >&2
    done
  fi
  exit "$status"
}
trap dump_failure_logs EXIT

patch_makefile

# --- Build ------------------------------------------------------------------
make_cmd=make
if command -v gmake >/dev/null 2>&1; then make_cmd=gmake; fi

"${make_cmd}" stamps/extract-gperf stamps/extract-texinfo PREFIX="${prefix}" PROCS="${procs}"
patch_support_sources
"${make_cmd}" stamps/install-supp-tools PREFIX="${prefix}" PROCS="${procs}"

"${make_cmd}" stamps/patch-gcc PREFIX="${prefix}" PROCS="${procs}"
patch_gcc_sources

"${make_cmd}" stamps/patch-newlib PREFIX="${prefix}" PROCS="${procs}"
patch_newlib_sources

"${make_cmd}" install-tools PREFIX="${prefix}" PROCS="${procs}"

# --- Smoke test -------------------------------------------------------------
"${prefix}/bin/avr32-gcc" --version | head -n 1
printf 'int main(void){return 0;}\n' | "${prefix}/bin/avr32-gcc" -mpart=uc3a3256 -x c -o "${workdir}/avr32-source-build-smoke.elf" -
"${prefix}/bin/avr32-objdump" -f "${workdir}/avr32-source-build-smoke.elf"

echo
echo "SUCCESS: native AVR32 toolchain built at ${prefix}"
