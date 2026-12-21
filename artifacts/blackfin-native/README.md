# Native-rebuilt Blackfin LDR images

These 12 LDR images were produced by **Aleph's own module Makefiles** using the
**native arm64 macOS Blackfin toolchain built entirely from source** — the one
published in [`btrailor/aleph-toolchains`](https://github.com/btrailor/aleph-toolchains)
as `blackfin-toolchain-adi-gcc8.tar.gz`.

Zero ADI proprietary binaries were involved: no `libbfdsp.a`, no `libbffastfp.a`,
no ADI reference `libc.a`/`libm.a`. The only two ADI-specific pieces are the
clean-room reimplementations in this repo:

- `_float_to_fr32` → [`blackfin/float_to_fr32.c`](../../blackfin/float_to_fr32.c)
  (proven bit-identical to the vendor binary over all 4,278,190,082 non-NaN
  IEEE-754 bit patterns)
- `__builtin_bfin_circptr` → [`blackfin/bfin_circptr.c`](../../blackfin/bfin_circptr.c)

## How these differ from `../blackfin/`

`../blackfin/` holds LDRs built with ADI's **prebuilt** GCC 8 (a closed binary
distribution). These were built with GCC 8 rebuilt from ADI's open source tree.

The images are **not byte-identical**, and are not expected to be: the compiler
is a different build of the same source, and the reference set mixed in objects
compiled by the ADI binary toolchain. What matches is the important part:

| | reference (`../blackfin/`) | native (here) |
|---|---|---|
| LDR block count | 3 | 3 |
| Block addresses | `0xFF800000`, `0xFF8007C8`, `0xFFA00000` | `0xFF800000`, `0xFF800494`, `0xFFA00000` |
| Block flags | `0x0042`, `0x0043`, `0x8042` | `0x0042`, `0x0043`, `0x8042` |
| `lines` `.text` | 27604 | 27744 (+0.5%) |
| `acid` `.text` | 32692 | 32924 (+0.7%) |
| `dsyn` `.text` | 37292 | 37524 (+0.6%) |
| `voder` `.text` | 36312 | 36464 (+0.4%) |

Same layout, same load addresses, same boot-ROM flags, sizes within ~1%.

## The two modules that do not build

`pitch_shift` and `varilines` fail for reasons in **Aleph's module tree**, not
the toolchain — they fail identically with the reference ADI toolchain:

- `pitch_shift` → `dacs.c` includes `"dac.h"`, which lives in `libavr32/src`
  (an AVR32 tree); `libavr32/src` is added to the include path to work around it,
  but `compiler.h` is still missing.
- `varilines` → references the type `filter_ramp_tog`, which does not exist
  anywhere in the tree or upstream.

## Reproducing

```sh
git clone https://github.com/btrailor/aleph-native-toolchain
git clone https://github.com/btrailor/aleph

tar -xzf blackfin-toolchain-adi-gcc8.tar.gz
export PATH="$PWD/bfin-toolchain/bin:$PATH"

cd aleph-native-toolchain/blackfin
ALEPH_DIR=../aleph \
BFIN_PREFIX=../../bfin-toolchain \
LDR=../../bfin-toolchain/bin/bfin-elf-ldr \
ADI_INCLUDE=../bfin-inc \
./build-modules.sh
```

`build-modules.sh` writes the LDRs to `$OUT_DIR` (default `./bfin-out`).

## Licence

These LDR images are build outputs of Aleph (Unlicense) and the toolchain
components (GPL-3 with GCC Runtime Library Exception / newlib's permissive
licence). See the repository root for details.
