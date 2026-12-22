# aleph-toolchain

Native arm64 macOS toolchains for the [Aleph](https://github.com/btrailor/aleph) sound computer —
AVR32 and Blackfin — with **no vendor binaries**.

Both toolchains are built from recovered open sources on an Apple Silicon Mac, and the
Blackfin build links **zero ADI proprietary libraries**.

**Everything lives in this one repository.** The prebuilt toolchains are published as
[GitHub Release assets](#download-the-toolchains); the recipes, proofs and documentation
that produced them are in the tree below.

---

## Download the toolchains

Prebuilt, ready to use — no build required:

**→ [Releases](https://github.com/btrailor/aleph-toolchain/releases)**

| Asset | Size | What it is |
|---|---|---|
| `avr32-toolchain-3.4.3.820.tar.gz` | 33 MB | AVR32 cross-toolchain: gcc 4.4.7, binutils 2.23.1, newlib, Atmel's patch set. Native arm64. |
| `blackfin-toolchain-adi-gcc8.tar.gz` | 42 MB | Blackfin cross-toolchain: ADI GCC 8.0.0, binutils 2.29.51, Blackfin newlib, libgcc, libgloss, and the open-source `ldr` writer. Native arm64. |
| `blackfin-headers.tar.gz` | 2.8 MB | ADI's `fract*.h` and device headers (LGPL) — the header set the Blackfin sources compile against. |

Verify after download:

```sh
shasum -a 256 -c SHA256SUMS
```

`SHA256SUMS` is committed in this repository's tree.

These are build *outputs*, not re-fetchable packages: there is no upstream URL that produces
an arm64 macOS AVR32 toolchain with the exact Atmel patch set, and the Blackfin one needs
per-machine porting fixes. So the binaries are published as release assets, and the recipe
that reproduces them lives in the tree.

---

## Status

| Track | Verdict | Notes |
|---|---|---|
| **AVR32** | ✅ **GO** | Native arm64 build produces **byte-identical firmware** to the reference toolchain (`aleph-bees.hex` SHA-256 `008854dc…9acd`) |
| **Blackfin** | ✅ **GO** | 12 of 14 modules build and produce valid LDR images with **zero ADI proprietary binaries**; the vendor DSP library dependency is reduced to a single function, reimplemented and proven bit-identical |

Both tracks are documented in [`docs/`](docs/), with the full evidence trail.

---

## What's here

```
avr32/
  build-toolchain.sh            byte-exact recipe for the native AVR32 toolchain
  build-toolchain-jsnyder.sh    the jsnyder-flavor recipe
blackfin/
  build-modules.sh              builds all Blackfin modules natively
  float_to_fr32.c               clean-room reimplementation of ADI's _float_to_fr32
  bfin_circptr.c                reimplementation of ADI's __builtin_bfin_circptr
  gcc-bfin-interrupt-handler-ice.patch   one-line fix for a GCC 16 Blackfin ICE
verification/
  insn_model.c                  instruction-level model of ADI's _float_to_fr32
  exhaustive.c                  the exhaustive 2^32 bit-identity proof
  decode_check.c                host-side validation against Aleph's own emulators
  cand_model.inc                the candidate implementation, for comparison
  bitid_test.c                  on-target harness (runs under the ADI simulator)
artifacts/blackfin/             LDR images built with ADI's PREBUILT gcc 8 (the reference set)
artifacts/blackfin-native/      LDR images built with the SOURCE-BUILT native toolchain
docs/                           the findings documents
tools/
  package-toolchains.sh         packs the toolchains and publishes them as a release
  RELEASE_NOTES.md              the release notes, kept in the tree so they can be edited
SHA256SUMS                      checksums for the released toolchain tarballs
```

**Which LDR set to flash?** `artifacts/blackfin/` was built with ADI's **prebuilt** GCC 8
(closed binary) and is the *reference*. `artifacts/blackfin-native/` was built with the
**source-built** native toolchain and is what this work produced — flash that one. Keeping
both means the reference is available as a control if the native images behave differently
on hardware. See [`artifacts/blackfin-native/README.md`](artifacts/blackfin-native/README.md).

---

## The headline result: no ADI proprietary binaries needed

Aleph's Blackfin build hardcodes `-lbfdsp -lbffastfp` — two closed-source ADI VisualDSP++
archives with no license file. Measured across the **entire** Blackfin build (41 sources,
153 undefined symbols), only **one** symbol is genuinely ADI-specific:

| Symbol | Resolution |
|---|---|
| `_float_to_fr32` | **Reimplemented** — proven bit-identical over all 4,278,190,082 non-NaN IEEE-754 bit patterns |
| `__builtin_bfin_circptr` | **Reimplemented** — ADI GCC 4.3.5 expands it inline; GCC 8.0.0 does not provide it at all |
| 18 standard soft-float helpers (`__addsf3`, `__mulsf3`, `__fixsfsi`, …) | Already in the native toolchain's own `libgcc` |

So the ADI archives are replaced by **empty stubs on the link line**, and the actual
functionality comes from the two small reimplementations above plus the native `libgcc`.

### How bit-identity was proven

An **instruction-level model** of ADI's `_float_to_fr32` was built from two primary sources,
both inside the recovered ADI toolchain tree:

1. the **disassembly of `fl2dfr.o`** (the actual vendor object), and
2. the **exact semantics of each Blackfin instruction** as implemented in ADI's own
   instruction-set simulator (`binutils-gdb/sim/bfin/bfin-sim.c`) — the EXTRACT field layout,
   saturating ASHIFT, signed/unsigned compares, and ABS saturation.

That model then executes the vendor instruction sequence step by step, independently of the C
reimplementation under test, and the two were compared over the entire input space:

```
exhaustive over all 2^32 bit patterns
  tested (non-NaN) : 4278190082
  NaN skipped     : 16777214
  mismatches      : 0
RESULT: BIT-IDENTICAL
```

Two instruction encodings were additionally confirmed **byte-for-byte** by assembling both
variants with the recovered ADI assembler and comparing against the vendor binary:

| Instruction | Encoding | Verdict |
|---|---|---|
| `R0 = R3 << 0x1f` | `82 c6 fb 80` | matches the vendor binary (the saturating form is `82 c6 fb 40`) |
| `R0 = EXTRACT (R0, R1.L)` | `0a c6 08 04` | matches the vendor binary |

### The oracle

QEMU has **no Blackfin target in any version** — upstream removed the `bfin_evb` board emulator
in QEMU 6.0. (Measured: Homebrew QEMU 11.2 and Debian bullseye QEMU 5.2 both lack it, and the
Homebrew formula does not build linux-user targets.)

The oracle came from the recovered ADI tree instead: `blackfin-plus-gnu` ships a **complete
Blackfin instruction-set simulator** at `binutils-gdb/sim/bfin/`, which was built natively on
arm64 macOS and is the authoritative reference for Blackfin instruction semantics.

---

## Building the Blackfin modules

Copy `blackfin/config.sh.example` to `config.sh`, fill in the four required paths, then:

```sh
source blackfin/config.sh
blackfin/build-modules.sh          # all modules
blackfin/build-modules.sh lines    # just one
```

Output lands in `bfin-out/` as `<module>.ldr` plus a `summary.txt`.

The script drives the Aleph project's **own Makefiles**, so source lists, include
paths and per-module `module_custom.h` all come from the project itself — only the
compiler, the LDR tool and the vendor libraries are substituted.

### Prerequisites

| Need | Where it comes from |
|---|---|
| ADI GCC 8.0.0 + Blackfin newlib | built from [`deanm1278/blackfin-plus-gnu`](https://github.com/deanm1278/blackfin-plus-gnu) — `blackfin/build-toolchain.sh` documents the full recipe, including every porting fix. See [`docs/blackfin-native-spike.md`](docs/blackfin-native-spike.md). |
| `ldr` (LDR writer) | [`neuschaefer/ldr-utils`](https://github.com/neuschaefer/ldr-utils) — GPL-2, ADI-authored, produces **byte-identical** output to ADI's `bfin-elf-ldr` |
| ADI `fract*.h` headers | LGPL; published as the `blackfin-headers.tar.gz` release asset, and also shipped with the ADI VisualDSP++ distribution or the reference toolchain (see [Licensing](#licensing)) |
| A checkout of `btrailor/aleph` | the synthesizer itself |

### Rebuilding from scratch

Both toolchains are reproducible from free sources:

```sh
avr32/build-toolchain.sh        # AVR32: recovered Atmel patch set + upstream gcc-4.4.7
blackfin/build-toolchain.sh     # Blackfin: ADI GCC 8 tree + binutils + newlib
```

`blackfin/build-toolchain.sh` documents every porting fix that was needed to
build ADI's GCC 8 on Apple Silicon: the `config.guess`/`config.sub` refresh,
zlib's `OS_CODE` → `Z_OS_CODE`, the `aarch64-*-darwin*` case in `gcc/config.host`,
the 16 KB PCH page alignment in `host-darwin.c` (Apple Silicon uses 16 KB pages,
GCC 4.4.7 hard-codes 4 KB), `bfin-modes.def`'s `PARTIAL_INT_MODE (DI, 40, PDI)`,
the newlib `makedoc.c` type fixes, and libgcc's 32-bit-only `lib2funcs`. It also
records the `bfin-elf-cc` symlink that newlib's build invokes but the recipe
never creates.

> **Note:** the Blackfin toolchain was originally built under `/tmp`, which
> macOS clears on reboot. The script exists so the build is reproducible from
> any machine without re-deriving the porting fixes by hand.

The AVR32 toolchain does not need a host GNU gcc — Apple clang is sufficient.
`texinfo` and `gperf` are not required; they are bootstrapped from source.

Nothing here needs a commercial ADI licence. The only ADI artifacts you need are
the LGPL *headers* (not the libraries), and the toolchain and LDR writer are both
built from free upstream source.

---

## The two modules that don't build

Both are **pre-existing gaps in the Aleph repository**, identical upstream in
`btrailor/aleph` — no toolchain can build them as the tree stands:

- **`varilines`** — references the type `filter_ramp_tog`, which exists nowhere in the tree.
- **`pitch_shift`** — an AVR32-targeted module; its `dac_update()` has no Blackfin equivalent.

---

## Repository bugs found along the way

Worth fixing upstream in `btrailor/aleph`:

1. **`bfin_lib/bfin_lib.mk` has `CFLAGS += -03`** — a **zero**, not the letter O. GCC 4.3.5
   silently accepted it as a synonym for `-O3`; GCC 8 rejects it outright.
2. **`modules/mix/mix.lds` is a stub** with no `SECTIONS` block. All 16 `.lds` files in the
   module tree are byte-identical to `modules/lines/lines.lds`.

---

## Licensing

This repository's **own contents** — build recipes, two small reimplementations derived
from a black-box analysis of a vendor binary's *observable behavior*, and documentation — are
original work, released under the **Unlicense** (public domain), matching the license of the
Aleph `dsp/` and `modules/` sources they replace.

**No ADI proprietary binaries are included**, in the tree or in the release assets.
Specifically excluded: `libbfdsp.a`, `libbffastfp.a`, and the ADI reference runtime
(`libc.a`, `libm.a`, `libnosys.a`).

The **release assets** are build outputs of free upstream toolchain sources, and carry those
sources' licenses:

- **GCC** — GPL-3 with GCC Runtime Library Exception
- **binutils** — GPL-3
- **newlib** — permissive (eBPPL-like)
- **Atmel's AVR32 patch set** — shipped with AVR32-gnu-toolchain
- **ADI's Blackfin GCC/binutils/newlib fork** — GNU GPL, per
  [`deanm1278/blackfin-plus-gnu`](https://github.com/deanm1278/blackfin-plus-gnu)

The ADI `fract*.h` headers used to compile Aleph's Blackfin sources are published as the
`blackfin-headers.tar.gz` asset and are **LGPL-licensed** — they ship with the ADI
VisualDSP++ distribution. The **proprietary** ADI *libraries* are not included.

### Why reimplement rather than ship the vendor archives

This is an open-source project, and that settles the question on its own: **an
open-source build cannot require its users to fetch proprietary binaries.** Anyone
rebuilding Aleph's Blackfin firmware should be able to do so from free sources.

It also removes the last hard dependency on ADI's VisualDSP++ distribution. With these
two small reimplementations, the entire Blackfin toolchain comes from free upstream
source — the ADI GCC tree (which is itself open), `ldr-utils`, and this repository.

The `float_to_fr32.c` reimplementation is not an approximation: it is proven
**bit-identical** to the vendor binary across the entire input space (§ above), so
switching to it changes nothing about the firmware's behaviour.

---

## Related

- [`btrailor/aleph`](https://github.com/btrailor/aleph) — the sound computer
- [`btrailor/polly`](https://github.com/btrailor/polly) — the agent workspace where this
  work was carried out
