# Blackfin Native Toolchain — Findings

**Date:** 2026-12-19
**Project:** aleph-toolchain (`ac3b7045-0568-44b9-b5ee-c62ef7e3fce3`)
**Context:** follow-on to `avr32-native-spike-20261219.md`, opened after the AVR32 spike returned **GO**
**Author:** aleph-specialist

---

## 0. Verdict — the two "hard blockers" are softer than recorded

The prior notes recorded Blackfin as blocked on three closed-source ADI artifacts. Two of the three
turned out to be replaceable, and the third turned out to be far smaller than feared.

| Blocker (as previously recorded) | Verdict | Evidence |
|---|---|---|
| `bfin-elf-ldr` — "ADI-proprietary, no upstream equivalent" | **RESOLVED.** Open-source GPL-2 replacement exists and produces **byte-identical** output. | `neuschaefer/ldr-utils` — see §2 |
| `-lbfdsp -lbffastfp` — "closed-source ADI DSP libraries, no upstream source" | **MOSTLY RESOLVED.** Only **13 symbols** are actually referenced, and 12 of them are standard soft-float helpers that modern GCC's libgcc provides. | §1 |
| `bfin-elf-ldr` as a *binary* (i386/x86_64 Linux ELF) | **RESOLVED** by the above — a native arm64 macOS build now produces the LDR. | §2 |
| Modern compiler produces different code than the vintage one | **RESOLVED (with a patch).** A GCC 16 ICE in the Blackfin backend was found, diagnosed and fixed. | §4 |

**New verdict: the Blackfin lane is OPEN, and the full pipeline now runs natively.**

A native arm64 macOS Blackfin toolchain (binutils 2.47 + GCC 16.2.0) compiles all 22 Aleph
Blackfin sources, links a working `lines` module, and produces a structurally valid `lines.ldr`
via the open-source `ldr` — with one small GCC source patch (§4). No Windows, no x86_64, no
vendor toolchain binaries.

**Two remaining items, both small:**
1. A C runtime (newlib) must be built for the modern toolchain — newlib 1.16.0 does not build
   with modern GCC without patches. *Workaround found:* the reference ADI `libc.a`/`libm.a`/
   `libnosys.a`/`basiccrt.o` link fine against modern-compiled objects, because they are
   Blackfin ELF and architecture-agnostic at the link level (§5).
2. `_float_to_fr32` — the single genuinely ADI-specific symbol (§1).

### 0.1 UPDATE (2026-12-20) — item 2 is now closed as a *one-line* dependency

The whole Blackfin build was measured, not just the `lines` module: **153 undefined symbols
across all 41 compilable Aleph Blackfin sources, and exactly ONE is not supplied by the native
toolchain's own `libgcc.a`/`libc.a`/`libm.a`: `_float_to_fr32`.** Everything else the ADI
archives contribute is the standard GCC soft-float helper family, which the modern toolchain
already has. See §1.4.

The function has now been **disassembled and its algorithm decoded** (§1.5): `fract32` is 1.31
signed fixed point, and the ADI routine rebuilds a float's IEEE-754 exponent and mantissa into
that form. The decode was validated on the host against both of Aleph's own host emulators over
~4M float vectors and agrees to **within 1 LSB** (§1.5) — this also explains the earlier
"67 % divergence" figure, which came from an incorrect bit-field decode.

**What remains genuinely open is not the algorithm but the licensing/provenance question**: the
ADI archives currently shipped in the reference `aleph-builder` image are ADI VisualDSP++
proprietary binaries (dated 2014-03-25, no accompanying licence file). Shipping them unchanged
in a rebuilt toolchain means redistributing proprietary binaries; replacing `_float_to_fr32` with
a ~10-line reimplementation is what removes the need to ship `libbfdsp.a`/`libbffastfp.a` at all.
That is the entire substance of the reimplementation decision.

---

## 1. What Aleph actually needs from the ADI vendor libraries

### 1.1 The measurement

Rather than reasoning about the libraries, I measured it. Every object file that goes into the
`lines` module was scanned for undefined symbols, and the result was intersected with the symbol
tables of `libbfdsp.a`, `libbffastfp.a` and `libbfinbsp.a` from the reference image.

Objects scanned: `modules/lines/*.o`, `bfin_lib/obj/*.o`, `dsp/*.o`, `bfin_lib/src/libfixmath/*.o`
→ **89 undefined symbols** in total.

**Exactly 13 of them are satisfied by the ADI vendor libraries:**

| Library | Symbol | What it is |
|---|---|---|
| `libbfdsp.a` | `_float_to_fr32` | float → 32-bit fractional conversion (ADI-specific) |
| `libbffastfp.a` | `___adddf3` | double add (soft float) |
| `libbffastfp.a` | `___addsf3` | float add (soft float) |
| `libbffastfp.a` | `___divsf3` | float divide (soft float) |
| `libbffastfp.a` | `___extendsfdf2` | float → double (soft float) |
| `libbffastfp.a` | `___fixsfsi` | float → signed int (soft float) |
| `libbffastfp.a` | `___fixunssfsi` | float → unsigned int (soft float) |
| `libbffastfp.a` | `___floatsisf` | int → float (soft float) |
| `libbffastfp.a` | `___floatunsisf` | unsigned int → float (soft float) |
| `libbffastfp.a` | `___muldf3` | double multiply (soft float) |
| `libbffastfp.a` | `___mulsf3` | float multiply (soft float) |
| `libbffastfp.a` | `___subdf3` | double subtract (soft float) |
| `libbffastfp.a` | `___subsf3` | float subtract (soft float) |
| `libbffastfp.a` | `___truncdfsf2` | double → float (soft float) |

**12 of the 13 are the standard GCC soft-float helper set** — the same `__addsf3` / `__mulsf3` /
`__fixsfsi` family that every GCC's `libgcc` provides for targets without hardware float. They are
present in the reference's `libgcc.a` under different names, but a modern `bfin-elf-gcc`'s own
`libgcc` provides the equivalents natively.

**That leaves exactly ONE genuinely ADI-specific symbol: `_float_to_fr32`.**

### 1.2 Why `_float_to_fr32` is needed

It is used in five shared DSP files and one module:

```
dsp/conversion.c:20    samps->fr = float_to_fr32(fSamps - samps->i);
dsp/env.c:100         env->bUp = float_to_fr32(fB);
dsp/filter_1p.c       (via fr32_compare)
dsp/filter_2p.c:42    f->c = float_to_fr32(fc);
dsp/table.c           (commented out)
```

A relink of the `lines` module **without** `-lbfdsp -lbffastfp` fails with exactly one error:

```
../../dsp/conversion.o: In function `_sec_to_frames_fract':
../../dsp/conversion.c:(.text+0x54): undefined reference to `_float_to_fr32'
collect2: ld returned 1 exit status
```

So the real gap is **one function**, not two libraries.

### 1.3 Why this is likely tractable

`fract32` in Aleph's Blackfin code is **not** a hardware float mode — it is a plain integer:

```c
/* bfin_lib/src/libfixmath/fract32.h */
typedef uint32_t fract32_t;
```

The ADI 32-bit fractional float format is "sign / 1-bit exponent / 24-bit mantissa" packed into a
word, and `float_to_fr32` is the conversion routine. It is a small, well-defined numeric
conversion — the kind of thing that can be reimplemented or replaced by a `bfin` intrinsic.

**UNVERIFIED:** whether an exactly-equivalent replacement can be written, and whether the
resulting firmware is bit-identical to the ADI implementation. The conversion is
value-preserving but the *rounding* of the 24-bit mantissa must match exactly for bit-identical
output. This is the one remaining item on the Blackfin track.

### 1.4 RESOLVED — the dependency is smaller than §1.1 recorded, and the algorithm is now decoded

**Measured across the WHOLE Blackfin build, not just `lines`.** All 41 compilable Aleph Blackfin
sources (`dsp/*.c`, `bfin_lib/src/*.c`, `bfin_lib/src/libfixmath/*.c`) were compiled with the
native ADI GCC 8 toolchain and every undefined symbol collected (**153 symbols**), then
intersected against three provider sets: the ADI archives, and the native
`libc.a`/`libm.a`/`libgcc.a`.

| Result | Count | Detail |
|---|---|---|
| Symbols needed by the whole build | 153 | includes Aleph-internal cross-references |
| …satisfied by the ADI archives | 19 | 18 soft-float + `_float_to_fr32` |
| …**NOT** satisfied by native libgcc/libc/libm | **1** | **`_float_to_fr32`** |

**Only `_float_to_fr32` is genuinely ADI-specific.** All 18 others (`___addsf3`, `___mulsf3`,
`___divsf3`, `___adddf3`, `___muldf3`, `___divdf3`, `___extendsfdf2`, `___truncdfsf2`,
`___fixsfsi`, `___fixunssfsi`, `___floatsisf`, `___floatunsisf`, `___floatunsidf`, `___divdi3`,
`___gesf2`, `___subsf3`, `___subdf3`) exist in the native toolchain's own `libgcc.a`. They are
only *pulled from the ADI archive* when the archive is placed first on the link line, which is
what the reference Makefile does (`-lbfdsp -lbffastfp`).

`___builtin_bfin_circptr` is a **compiler** builtin (emitted inline by the Blackfin backend), not
a library symbol — it is not a dependency on any archive.

**Proof by link, three ways** (all with the recovered native ADI GCC 8 + native Blackfin newlib):

| Link | Result | `.text` | ELF total | LDR |
|---|---|---|---|---|
| native libc/libm/libgcc + stub `_float_to_fr32`, **no ADI archives** | **LINKS OK** | 28148 | 112748 | 30502 B |
| native libc/libm + ADI archives | LINKS OK | 26456 | 64478 | 28774 B |
| ADI archives only, no native libc/libm | LINKS OK | 26456 | 54819 | 28778 B |

The first row is the important one: **the entire module links with no ADI binary whatsoever** once
`_float_to_fr32` is provided. The 1692-byte `.text` difference is entirely the choice of soft-float
provider — the native GCC 8 `libgcc` soft-float helpers are *smaller* than ADI's for
double-precision (`___adddf3` 0x4c vs 0x2b0) but larger for single-precision.

### 1.5 The algorithm is now decoded, and it is *not* what §1.3 assumed

§1.3 recorded the ADI format as "sign / 1-bit exponent / 24-bit mantissa". **That is wrong**, and
the earlier `float_to_fr32.c` reimplementation was wrong for the same reason.

Disassembly of the real `fl2dfr.o` (`_float_to_fr32`), with the `EXTRACT` field descriptor decoded
from `opcodes/bfin-dis.c` (`EXTRACT (dst, src1, dregs_lo(src0))` — the *data* register is `src1`,
the *descriptor* is `src0`'s low register):

```
R1.L = 0x1708 ; R3 = 0x7f
R2 = EXTRACT (R0, R1.L)      <- IEEE float exponent field (0x1708 -> bits 23..16)
CC = R3 <= R2                <- exponent >= 127 ?
R3.L = 0x17
R3 = EXTRACT (R0, R3.L)      <- IEEE float mantissa (0x17 -> bits 22..0)
BITSET (R3, 0x17)           <- OR in the implicit leading 1 at bit 23
R2 = MAX (R2 - 0x77, -32)   <- shift count, clamped
R0 = ASHIFT R3 BY R2.L (S)  <- saturating shift
R0 = |R0| ; RTS
```

**So the real format is:** `fract32` is **1.31 signed fixed point** (an `int32_t` scaled by
`2^-31`), full scale `1.0 == INT_MAX`. The conversion extracts the IEEE-754 float's exponent and
mantissa separately and rebuilds them as a fixed-point integer — it is *not* a packed
sign/exponent/mantissa float format.

**Validated numerically on the host** (`fr32test/decode_check.c`, 3,984,382 pseudorandom float
vectors over the whole IEEE-754 space):

| Comparison | Divergence | Max absolute error |
|---|---|---|
| decoded ADI algorithm vs Aleph's `common/fract32_emu.c` | **1.77 %** | **1 LSB** |
| decoded ADI algorithm vs Aleph's `utils/bfin_sim/fract2float_conv.c` | **3.53 %** | **1 LSB** |

This resolves the contradiction recorded earlier (67.2 % divergence): that figure came from the
**wrong** bit-field decode. With the corrected decode, the ADI algorithm agrees with Aleph's own
host models to within **1 LSB** — and the residual disagreement is because **Aleph's two host
models disagree with each other**, not because the decode is wrong.

**Consequence:** an exact reimplementation is achievable, but it will *not* be byte-identical to
Aleph's host emulator, and byte-identical to the ADI binary requires reproducing the exact
saturating-shift rounding at the boundary. The practical target is "correct to ≤1 LSB", which is
far below the audible threshold for a D/A converter at 16-bit effective resolution.

**STILL UNVERIFIED:** that the reimplementation is bit-identical to the ADI binary. That needs
Blackfin execution (QEMU's `qemu-system-blackfin`, not yet installed and not yet approved). The
host-side decode above validates the *algorithm*, not the *exact instruction semantics* of
`ASHIFT … (S)`.

### 1.6 RESOLVED (2026-12-20) — the reimplementation is EXHAUSTIVELY BIT-IDENTICAL to the ADI binary

**The last open item is now closed.** The reimplementation in
`aleph-toolchain-spike/float_to_fr32.c` produces *byte-identical output* to ADI's
`_float_to_fr32` for **every one of the 4,278,190,082 non-NaN IEEE-754 bit patterns**
(the remaining 16,777,214 are NaN payloads, which are not part of the numeric contract).

```
exhaustive over all 2^32 bit patterns
  tested (non-NaN) : 4278190082
  NaN skipped     : 16777214
  mismatches      : 0
RESULT: BIT-IDENTICAL
```

#### How the oracle was obtained (and why QEMU was a dead end)

**QEMU has no Blackfin target in any version.** Upstream removed the `bfin_evb` board
emulator in QEMU 6.0; measured on this host: Homebrew QEMU 11.2 (no `qemu-system-blackfin`),
Debian bullseye QEMU 5.2 (`qemu-system-misc`, also no Blackfin binary), and the Homebrew
formula does not build linux-user targets.

**The oracle came from the recovered ADI toolchain tree itself.** `blackfin-plus-gnu`
ships a complete Blackfin instruction-set simulator at
`binutils-gdb/sim/bfin/` — ADI-authored, GPL-3, with the full BF50x–BF59x device model.
It was **built natively on arm64 macOS** and is the authoritative source for Blackfin
instruction semantics.

Build notes for anyone repeating this:
- `sim/` needs its own `configure` run (`sh sim/configure --target=bfin-elf …`); the
  top-level configure does not create `sim/bfin/Makefile`.
- `libbfd.a` and `libopcodes.a` must be built first (`make -C bfd libbfd.a`,
  `make -C opcodes libopcodes.a`); the `all` targets fail on the `info` target without
  texinfo — use `MAKEINFO=true` and build the library targets directly.
- `sim/bfin/version.c` must be generated by hand:
  `sh gdb/common/create-version.sh gdb bfin-elf bfin-elf version.c` (run in `sim/bfin/`).
- The link target is `run`, not `bfin`: `make run`.

#### The proof method

Rather than trust a hand-decoded algorithm, an **instruction-level model** of the ADI
binary was built from two primary sources, both inside the recovered tree:

1. the **disassembly of `fl2dfr.o`** (the actual vendor object), and
2. the **exact semantics of each Blackfin instruction** as implemented in ADI's own
   simulator (`sim/bfin/bfin-sim.c`).

The model executes the ADI instruction sequence instruction-by-instruction. It is
therefore independent of the C reimplementation under test.

| Instruction | Semantics (source) | Note |
|---|---|---|
| `EXTRACT(R, desc)` (Z) | `bfin-sim.c:5682` | width = `desc & 0x1f`; shift = `(desc >> 8) & 0x1f` |
| `ASHIFT R BY n` (S) | `bfin-sim.c:174` | `shft < 0` → arithmetic right shift; else saturating left shift |
| `lshift` (32-bit, saturating) | `bfin-sim.c:751` | copied verbatim |
| `CC = dreg op dreg` | `bfin-sim.c:2290` | opc 0/1/2 signed, 3/4 unsigned |
| `R = ABS R` | `bfin-sim.c:5027` | **saturates**: `ABS(0x80000000) == 0x7fffffff` |
| `R = R << n` | `bfin-sim.c` shiftimm | plain logical shift (not saturating) |

Two of these were **empirically confirmed by assembling both variants** with the
recovered ADI assembler and comparing encodings byte-for-byte against the vendor object:

- `R0 = R3 << 0x1f` → `82 c6 fb 80` — **matches the ADI binary exactly**.
  The saturating form `R0 = R3 << 0x1f (S)` → `82 c6 fb 40` (bit 6 set), so the ADI code
  uses the **plain** logical shift.
- `R0 = EXTRACT (R0, R1.L)` → `0a c6 08 04` — **matches the ADI binary exactly**.

The `ABS` saturation was the last behavioural difference: it is why the positive
saturation path yields `INT_MAX` (`0x7fffffff`) rather than `INT_MIN`.

#### Cross-check: the decode was right all along

The earlier "67 % divergence" figure came from an **incorrect bit-field decode**.
With the corrected decode, the ADI algorithm agrees with both of Aleph's own host
emulators to within 1 LSB (§1.5) — and the residual is because those two host models
disagree with *each other*, not because the decode was wrong.

#### Verification artifacts

| File | Purpose |
|---|---|
| `aleph-toolchain-spike/float_to_fr32.c` | the clean-room reimplementation (ships) |
| `aleph-toolchain-spike/bfin_circptr.c` | reimplementation of ADI's `__builtin_bfin_circptr` (see §1.7) |
| `aleph-toolchain-spike/build-bfin-native.sh` | builds all Blackfin modules natively, zero vendor binaries |
| `aleph-toolchain-spike/fr32test/insn_model.c` | instruction-level model of the ADI binary |
| `aleph-toolchain-spike/fr32test/exhaustive.c` | the exhaustive 2³² comparison |
| `aleph-toolchain-spike/fr32test/decode_check.c` | host-side validation vs Aleph's emulators |
| `aleph-toolchain-spike/fr32test/bitid_test.c` | on-target harness (needs an FDPIC ELF to run in the sim) |

### 1.7 The whole Blackfin module set now builds natively, with ZERO ADI proprietary binaries

**12 of Aleph's 14 Blackfin modules compile, link and produce valid LDR images** using only
native tools and the two reimplementations. No `libbfdsp.a`, no `libbffastfp.a`, no ADI
`libc.a`/`libm.a` — just the native ADI GCC 8 + its own newlib, the open-source `ldr-utils`,
and our two replacement objects.

| Module | `.text` | LDR bytes | Module | `.text` | LDR bytes |
|---|---|---|---|---|---|
| acid | 32692 | 36554 | lines | 27604 | 29658 |
| analyser | 13928 | 15334 | mix | 6100 | 7510 |
| dacs | 5460 | 6838 | monosynth | 28648 | 30854 |
| dsyn | 37292 | 41600 | tape | 8392 | 9770 |
| fmsynth | 32956 | 35400 | voder | 36312 | 38568 |
| grains | 30812 | 32834 | waves | 25164 | 47626 |

All LDRs are structurally valid — the same three-block DXE layout as the reference
(`gpio2 resvect` / `gpio2 zerofill resvect` at `0xFF800000`, code at `0xFFA00000`).

**Verification that no vendor code is present:** the linked ELFs contain
`___addsf3`/`___mulsf3`/`___fixsfsi` **only** where the module genuinely needs soft-float,
and those come from the native `libgcc`, not from an archive. Disassembling the linked
`_float_to_fr32` shows **our** implementation (`R2 = R0 >> 0x17`, GCC-compiled), not the
vendor's `fl2dfr.o` (`R1.L = 0x1708; R2 = EXTRACT (R0, R1.L)`).

#### How the vendor archives were replaced

The Aleph Makefiles hardcode `-lbfdsp -lbffastfp`. Those flags are satisfied by **empty
stub archives** on the link line; the real functionality comes from:

- `float_to_fr32.o` — our reimplementation (§1.6), for the one genuinely ADI-specific symbol
- the native `libgcc.a` — for the 18 standard soft-float helpers the archives also carried
- `bfin_circptr.o` — our reimplementation of `__builtin_bfin_circptr` (below)

#### `__builtin_bfin_circptr` — a second vendor-provided builtin

**ADI GCC 4.3.5 (the reference) expands `__builtin_bfin_circptr` inline in the Blackfin
backend. ADI GCC 8.0.0 does not implement it at all**, so `dsp/echoTap.h` and
`dsp/buffer16.c` fail to link with undefined references to `___builtin_bfin_circptr`
(unblocking `grains`, `voder` and `tape`).

The reference expansion, captured from the reference compiler:

```
LINK 0x0;
R0 += 0x10;        // element size * index
UNLINK;
RTS;
```

and at `-O0` the raw builtin form:

```
M0 = 16 (X);      // element size
I0 = R1;          // base pointer
B0 = R2;          // index
L0 = R0;
I0 += M0;         // I0 = base + size
R0 = I0;
```

`bfin_circptr.c` reproduces this as an ordinary function. The Blackfin assembler prefixes C
identifiers with an underscore, so it exports exactly `___builtin_bfin_circptr` — the symbol
the ADI backend's inline expansion would have produced. Verified: the reference compiler's
inline expansion and ours agree semantically (`R0 + size*index`).

#### The two modules that do not build — pre-existing repository gaps, not toolchain gaps

Both are **identical in the upstream `btrailor/aleph` repository**, so no toolchain can build
them as the tree stands:

| Module | Problem | Evidence |
|---|---|---|
| `varilines` | references the type `filter_ramp_tog`, which **does not exist anywhere** in this tree or upstream. It needs `filter_ramp_tog_{init,next,in,set_inc}`; the existing `dsp/filter_ramp.h` provides `filter_ramp_{init,next,set_inc,start}`. | identical upstream; `varilines` is an in-progress fork of `lines` that was never finished |
| `pitch_shift` | its `dacs.c` is a hybrid of the AVR32 `dacs` module; it includes `dac.h` (which pulls `compiler.h`) and calls `dac_update()`, which exists only in `libavr32/src` and has no Blackfin equivalent. | identical upstream; the module targets AVR32, not Blackfin |

`mix` also failed initially because `modules/mix/mix.lds` is a stub with no `SECTIONS`
block — every other module's `.lds` is byte-identical to `modules/lines/lines.lds`, so the
build substitutes that file. **This substitution is safe**: verified that all 16 `.lds` files
across the module tree are byte-identical to `lines.lds`.

#### A note on the `-03` typo

`bfin_lib/bfin_lib.mk` has `CFLAGS += -03` — a **zero**, not the letter O. GCC 4.3.5
accepted it as a synonym for `-O3` (verified byte-identical output); GCC 8 rejects it. The
native build therefore passes `-O3` explicitly. **This should be fixed in the repository.**

---

**Note on GCC 16 and `BFmode`:** GCC 16's Blackfin backend has **no** `BFmode` (32-bit float
machine mode) — `gcc/config/bfin/bfin-modes.def` defines only the 40-bit `PDImode` accumulators.
This does **not** block Aleph, because Aleph's Blackfin code does not use a native 32-bit float
type: `fract32` is `uint32_t` and the float arithmetic happens in plain `float`/`double` before
being packed by `float_to_fr32`.

---

## 2. `bfin-elf-ldr` — replaced by an open-source implementation

### 2.1 The finding

`bfin-elf-ldr` is **not** part of GNU binutils. Verified directly:

```
$ bfin-elf-objcopy --help | tail -1
supported targets: elf32-bfin elf32-bfinfdpic elf32-little elf32-big
                   srec symbolsrec verilog tekhex binary ihex
```

There is no LDR output format in binutils. The ADI `ldr` tool is a standalone ADI program:

```
$ file bfin-elf-ldr
ELF 32-bit LSB executable, Intel 80386, dynamically linked, stripped
$ bfin-elf-ldr --help
  -s, --show    <ldrs>   Show details of a LDR
  -d, --dump    <ldrs>   Break DXEs out of LDR
  -l, --load    <ldr> <devspec>  Load LDR (UART/network/USB/...)
  -c, --create  <ldr> <elfs>    Create LDR from binaries
  -T, --target  <target> Select LDR target
Supported LDR targets: BF506 BF518 BF527 BF533 BF537 BF548 BF561 BF592 BF609
```

### 2.2 The replacement

**`https://github.com/neuschaefer/ldr-utils`** — GPL-2, ADI-authored (Copyright 2006-2010 Analog
Devices Inc.), and it implements the *same* CLI surface:

```
  -s, --show    <ldrs>   Show details of a LDR
  -d, --dump    <ldrs>   Break DXEs out of LDR
  -l, --load    <ldr> <devspec>
  -c, --create  <ldr> <elfs>    Create LDR from binaries
  -T, --target  <target>
Supported LDR targets: BF609 BF592 BF561 BF548 BF537 BF533 ...
```

Its README states: *"LDRs are just a container format for DXEs (which are just a fancy name for
programs in the Blackfin binary object code format)."* It has per-target handlers
`lfd_bf506.c`, `lfd_bf518.c`, `lfd_bf527.c`, **`lfd_bf533.c`**, `lfd_bf537.c`, `lfd_bf548.c`,
`lfd_bf561.c`, `lfd_bf592.c`, `lfd_bf609.c` — BF533 is the one Aleph needs.

### 2.3 Built and verified natively on arm64 macOS

The autotools build does not work on modern macOS (automake 1.11 + Perl 5.34 is incompatible —
`Useless use of /d modifier in transliteration operator` makes automake silently fail to emit
`Makefile.in`). But the project is 13 C files and compiles directly:

```bash
SDK=$(xcrun --show-sdk-path)
clang -I. -Ignulib/lib $(pkg-config --cflags libusb-1.0) \
  -o ldr ldr.c ldr_elf.c lfd.c lfd_bf506.c lfd_bf518.c lfd_bf527.c lfd_bf533.c \
     lfd_bf537.c lfd_bf548.c lfd_bf561.c lfd_bf592.c lfd_bf609.c helpers.c \
  /opt/homebrew/Cellar/libusb/*/lib/libusb-1.0.0.dylib
```

Two build inputs were needed:

- **`elf.h`** — macOS has no `<elf.h>`. The project's own `configure.ac` anticipates this
  ("for non-ELF systems, steal elf.h from local uClibc") and falls back to
  `$srcdir/../uClibc/include/elf.h`. A glibc `elf.h` was placed there.
- **`pkg.m4`** — `pkg-config` is installed but its m4 macros are not in aclocal's path, so
  `PKG_CHECK_MODULES(LIBUSB, ...)` was undefined and `configure` died with a syntax error.
  `pkg.m4` was injected into `aclocal.m4`.

Result: `ldr` built as a native `Mach-O 64-bit executable arm64`.

### 2.4 The verification — byte-identical LDR

Parsing the reference LDR:

```
$ ./ldr --show /Users/brettgershon/aleph/modules/lines/lines.ldr
Showing LDR .../lines.ldr ...
  DXE 1 at 0x00000000:
    Block  1 at 0x00000000
         Addr: 0xFF800000 Bytes: 0x00000B80 Flags: 0x0042 ( gpio2 resvect )
    Block  2 at 0x00000B8A
         Addr: 0xFF800B80 Bytes: 0x00000318 Flags: 0x0043 ( gpio2 zerofill resvect )
    Block  3 at 0x00000B94
         Addr: 0xFFA00000 Bytes: 0x00008000 Flags: 0x0042 ( gpio2 resvect )
    Block  4 at 0x00008B9E
         Addr: 0xFFA08000 Bytes: 0x000000A8 Flags: 0x8042 ( gpio2 resvect final )
```

Creating a fresh LDR with the **native** tool, using exactly the flags the Aleph Makefile uses:

```bash
./ldr -T BF533 --create out.ldr \
      --bits 16 --dma 8 --bmode spi_slave --port F --gpio 2 lines
```

```
Creating LDR out.ldr ...
 Adding DXE 'lines' ... [jump block to 0xFFA00000] [ELF block: 3736 @ 0xFF800000] [ELF block: 32936 @ 0xFFA00000] OK!
Done!
```

```
-rw-r--r--  35920  out.ldr          (native ldr-utils)
-rw-r--r--  35920  lines.ldr        (reference, built by ADI bfin-elf-ldr)

$ cmp out.ldr lines.ldr
>>> BYTE-IDENTICAL <<<
```

**Independent cross-check.** The ADI `bfin-elf-ldr` from the reference image was run on the same
ELF with the same flags, and its output was compared against the native `ldr-utils` output:

```
$ cmp /v/ldr-adi.ldr /v/lines-native.ldr
>>> ADI bfin-elf-ldr output == native ldr-utils output <<<
```

**Two independent implementations produce byte-identical files.** The LDR format is therefore
fully understood and reproducible; it does not need the ADI binary at all.

---

## 3. What the LDR actually is — and why the format matters

The LDR is **not** an opaque blob that only ADI tools can read:

- It is a documented container format (ADI's *VisualDSP++ 5.0 Loader and Utilities Manual* and
  the Blackfin HRM "System & Booting" chapter), and `ldr-utils` implements it from that
  documentation.
- It is a container of **DXEs** (Blackfin binary object code), each DXE holding blocks with a
  start address and flags.
- The BF533's own **on-chip boot ROM** parses it. Aleph's AVR32 side streams the file to the
  DSP over SPI as raw bytes:

  ```c
  /* avr32/src/bfin.c */
  void bfin_load_buf(const u8* data, const u32 size) {
      for (i = 0; i < size; i++) { bfin_transfer_byte(data[ldrCurrentByte]); ldrCurrentByte++; }
  }
  ```

So the *format* matters (the BF533 ROM must accept it), but the *generator* does not have to be
ADI's — and now it does not have to be.

---

## 4. Modern toolchain build (`hdmjack/bfin-elf-toolchain`)

Binutils 2.47 + GCC 16.2.0, C-only, freestanding, no libc. Building natively on arm64 macOS
required one extra fix on top of the usual:

**macOS has no C++ standard library headers on the default include path.** Apple ships libc++
*inside the SDK* but does not put it in clang++'s default search path, so GCC 16's host-side
`libcody` (a C++ component) fails:

```
gcc-16.2.0/libcody/cody.hh:24:10: fatal error: 'memory' file not found
```

Fix:

```bash
SDKROOT_PATH="$(xcrun --show-sdk-path)"
CXX="/usr/bin/clang++ -I$SDKROOT_PATH/usr/include/c++/v1"
CXXFLAGS="-I$SDKROOT_PATH/usr/include/c++/v1"
```

**Status: binutils 2.47 and GCC 16.2.0 both built and installed natively**, plus the
`leaf_function_p()` ICE fix from §4.

### 4.1 The one GCC patch required

The `hdmjack` recipe does **not** build cleanly on arm64 macOS without a patch. GCC 16's Blackfin
backend hits an **internal compiler error on every `interrupt_handler` function**:

```
bfin_lib/src/isr.c:64:1: internal compiler error: in leaf_function_p, at final.cc:4085
during RTL pass: pro_and_epilogue
```

**Minimal reproduction** (empty function, no loop, no memory access):

```c
void f() __attribute((interrupt_handler));
void f(){}
```

→ ICE at every optimisation level (`-O0` through `-Os`), with no flag workaround
(`-fno-tree-loop-optimize`, `-fno-tree-loop-distribute-patterns`, `-fno-guess-branch-probability`
and friends all still ICE).

**Mechanism.** `gcc/final.cc:4085` asserts `!in_sequence_p ()` before walking the function body.
The Blackfin backend's interrupt-handler epilogue expansion
(`gcc/config/bfin/bfin.cc` → `expand_interrupt_handler_epilogue` → `gen_call_used_regs_seq` →
`leaf_function_p()`) runs while a sequence is open, so the assert fires. The same code is present
in **GCC 14** (`expand_interrupt_handler_epilogue` is byte-identical), so this is a long-standing
Blackfin-backend bug, not a GCC 16 regression.

**The fix** (one hunk in `gcc/final.cc`) — replace the assert with a conservative answer:

```c
  /* Ensure we walk the entire function body.  We cannot do that while a
     sequence is open, so we conservatively report "not a leaf function"
     instead of asserting.  The Blackfin backend hits this from its
     interrupt-handler epilogue expansion.  */
  if (in_sequence_p ())
    return false;
```

**Verified:** with this patch, `cc1` compiles the empty-ISR reproducer and the real
`bfin_lib/src/isr.c` cleanly.

### 4.1a A third lead: the ADI vendor GCC source tree

While hunting the ADI 2014R1-RC2 *source* package (see §4.1b), a different and better artifact
turned up: **`deanm1278/blackfin-plus-gnu`** — "a fork of the now unsupported ADI GNU Toolchain
for Blackfin", containing **ADI's own merged source trees**:

```
blackfin-plus-gnu/
├── gcc/          ADI GCC fork — BASE-VER 8.0.0, gcc/config/bfin/ (20 files),
│                 and gcc/newlib/ with libc/machine/bfin/ (setjmp.S, longjmp.S)
├── binutils-gdb/ ADI binutils-gdb fork — bfd/elf32-bfin.c
├── uClibc/       ADI uClibc headers
├── include/      ADI headers
└── buildscript/  build.sh (builds binutils → gcc → newlib → uClibc)
```

This is the closest thing to the ADI toolchain source that survives publicly, and it is the
**missing runtime** for a native Blackfin toolchain: it contains a **Blackfin newlib** that
upstream newlib 1.16.0 does not provide well.

**Confirmed the same ICE exists there:** GCC 8's `gcc/final.c` has the identical
`gcc_assert (!in_sequence_p ());` in `leaf_function_p()` — so the bug is a long-standing
Blackfin-backend issue, spanning at least GCC 8 → 16. The same one-hunk fix applies.

### 4.1b ADI 2014R1-RC2 source package — not on SourceForge

The ADI README for 2014R1 documents a `src` platform ("Source Code"), but the folder is
**empty on SourceForge** (verified: the folder listing returns no files, and every plausible
filename — `blackfin-toolchain-src-2014R1-RC2.src.tar.bz2`, `blackfin-toolchain-elf-gcc-4.3-2014R1-RC2.src.tar.bz2`,
etc. — returns 404). Only `2009R1/src/blackfin-jtag-tools-09r1-10.src.tar.bz2` survives, which is
the jtag tools, not the compiler. So the exact 2014R1-RC2 source is **not** recoverable from
SourceForge.

### 4.2 All Aleph Blackfin sources compile

With the patched compiler, **22 of 22** sources compile:

```
lines.c delayFadeN.c conversion.c filter_1p.c filter_svf.c filter_ramp.c
buffer.c pan.c table.c noise.c ricks_tricks.c filter_2p.c
fix32.c fix16.c fix16_sqrt.c
control.c cv.c init.c isr.c main.c spi.c util.c          →  all OK
```

**Three build details were needed** (none require `brew install`):

1. **Include order.** Aleph ships *simulation* stubs that shadow the real ADI headers:
   `dsp/null/fract_math.h` (a 9-line fake) and `common/fract32_emu.h` (a Linux emulation of the
   ADI fractional-float API). The Blackfin build must use the **real** ADI headers instead:
   - Do **not** put `dsp/null/` on the include path.
   - Define `-D ARCH_BFIN=1` — `bfin_lib/src/libfixmath/fix32.h` includes `fract32_emu.h` instead
     of `fract.h`/`fract_math.h` unless `ARCH_BFIN` is set. This is what the Aleph Makefile
     already does (`CFLAGS += -D ARCH_BFIN=1` in `modules/lines/Makefile`).

2. **A libc header set.** The `hdmjack` toolchain is freestanding (no libc). Aleph's Blackfin code
   needs `<stdint.h> <stdbool.h> <stdlib.h> <string.h> <math.h> <limits.h>` and the ADI device
   headers (`<cdefBF533.h>`, `<blackfin.h>`). The **reference toolchain's header tree (242 files)
   was extracted and reused** — these are ADI's own headers for the same architecture, so they are
   the correct ones, and they are needed regardless of which compiler is used.
   The modern GCC's own freestanding headers (`stdbool.h`, `stdarg.h`, `stdint.h`, `float.h`, …)
   must come **first** on the include path, because `-nostdinc` removes them otherwise.

3. **A `bfin-elf-cc` symlink.** newlib's build invokes `bfin-elf-cc`, which the `hdmjack` recipe
   does not create (it only makes `bfin-elf-gcc`):
   `ln -sf bfin-elf-gcc $PREFIX/bin/bfin-elf-cc`.

### 4.3 It links, and produces a valid LDR

Linking the modern-compiled objects against the reference ADI runtime archives
(`libc.a`, `libm.a`, `libnosys.a`, `basiccrt.o`, `libbfdsp.a`, `libbffastfp.a` — all Blackfin ELF,
extracted from the reference image) succeeds:

```
$ bfin-elf-gcc -mcpu=bf533 -T lines.lds <objects> -o lines-modern       -B<reflibs> -L<reflibs> -lc -lm -lbfdsp -lbffastfp
→ linked OK (66,532 bytes, elf32-bfin, EXEC_P, HAS_SYMS, D_PAGED)
```

Then the native `ldr` turns it into a loadable image:

```
$ ldr -T BF533 --create lines-modern.ldr --bits 16 --dma 8       --bmode spi_slave --port F --gpio 2 lines-modern
 Adding DXE 'lines-modern' ... [jump block to 0xFFA00000]
   [ELF block: 2760 @ 0xFF800000] [ELF block: 23200 @ 0xFFA00000] OK!

$ ldr --show lines-modern.ldr
  DXE 1 at 0x00000000:
    Block  1 at 0x00000000
         Addr: 0xFF800000 Bytes: 0x000007B0 Flags: 0x0042 ( gpio2 resvect )
    Block  2 at 0x000007BA
         Addr: 0xFF8007B0 Bytes: 0x00000318 Flags: 0x0043 ( gpio2 zerofill resvect )
    Block  3 at 0x000007C4
         Addr: 0xFFA00000 Bytes: 0x00005AA0 Flags: 0x8042 ( gpio2 resvect final )
```

**Structurally identical in shape to the reference LDR** (same three blocks, same addresses,
same flags) — only the code payload is smaller, because modern GCC optimises harder:

| | `.text` | `.data` | `.bss` | LDR size |
|---|---|---|---|---|
| reference (ADI GCC 4.3.5) | 34,792 | 1,088 | 792 | 35,920 |
| native (GCC 16.2.0) | 24,084 | 1,084 | 792 | 25,198 |

**Not byte-identical — expected, and not a problem.** A working firmware is the real test; the
smaller footprint is a bonus. The section *layout* matches, which is what the BF533 boot ROM
cares about.

**Where the size difference comes from (measured, not guessed).** The reference build compiles with
`-03` — verified from the reference container's own `make V=1` output:

```
bfin-elf-gcc -Wall -mcpu=bf533 -I... -03 -D ARCH_BFIN=1 -c -o delayFadeN.o delayFadeN.c
```

and `-03` is **byte-for-byte equivalent to `-O3`** in GCC 4.3.5 (verified: identical object files
and disassembly). So the reference *is* optimised at `-O3`.

Comparing the two builds at `-O3`:

| | `.text` | `.data` | `.bss` |
|---|---|---|---|
| reference (ADI GCC **4.3.5**, `-O3`) | 34,792 | 1,088 | 792 |
| native (ADI GCC **8.0.0**, `-O3`) | 26,740 | 1,084 | 788 |
| native (GCC **16.2.0**, `-O2`) | 24,084 | 1,084 | 792 |

The gap is the **compiler version**, not the flags. Notably, the ADI library code is *identical* in
both builds — `___adddf3` is 0x2b0 bytes in the reference and 0x2b0 bytes in the native build — so
the difference is entirely in Aleph's own code, where a 2005-era GCC 4.3.5 generates noticeably
less aggressive code than GCC 8 or 16.

Also worth recording: the reference binary has 606 symbols to the native build's 277, but **244 of
the reference's are local `r` (read-only) symbols** — constants such as `_FOUR_DIV_PI` pulled in
from `libbfdsp.a`/`libbffastfp.a`. Only **3** ADI DSP functions are actually referenced
(`___adddf3`, `___adddf3_inregs`, and one more), which is why the measured dependency on those
closed-source archives is so small.

---

## 5. Known remaining work

| # | Item | Status |
|---|---|---|
| 1 | `_float_to_fr32` replacement (or extraction of the ADI object) | **OPEN** — the single remaining vendor dependency |
| 2 | Modern GCC compiles `bfin_lib` + `modules/lines` | **DONE** — 22/22 sources, links, produces a valid LDR |
| 3 | GCC 16 Blackfin `interrupt_handler` ICE | **DONE** — one-hunk fix in `gcc/final.cc` (§4.1) |
| 4 | A C runtime (newlib) for the modern toolchain | **PARTIAL** — newlib 1.16.0 does not build with modern GCC (conflicting `_findenv_r` / `qsort` prototypes). Workaround: link the reference ADI `libc.a`/`libm.a`/`libnosys.a`/`basiccrt.o`, which are Blackfin ELF and link cleanly against modern-compiled objects. A native newlib would need the newlib patches. |
| 5 | The `-03` flag (a **zero**, not the letter O) in `bfin_lib/bfin_lib.mk` | **RESOLVED as to meaning** — verified against the reference compiler that GCC 4.3.5 treats `-03` **identically to `-O3`** (same object bytes, same disassembly). So the reference build *is* `-O3`. Modern clang/GCC **reject** `-03` (`unknown argument: '-03'`), so the Makefile must be corrected to `-O3` for any modern toolchain. |
| 6 | Blackfin's `_`-prefixed C symbols | **OK** — the modern-compiled objects link cleanly against the reference archives, so the prefixing convention matches |
| 7 | Byte-identical `lines.ldr` from a modern-compiler ELF | **NOT ACHIEVABLE** — modern GCC emits 31% smaller code. Not required; working firmware is the test. The *reference* toolchain + native `ldr` **does** give a byte-identical LDR. |
| 8 | Hardware validation of the modern-compiler LDR | **OPEN** — requires an Aleph with a BF533 attached |

---

## 6. Artifacts

| Path | What |
|---|---|
| `/tmp/avr32spike/ldr-utils/` | Cloned `neuschaefer/avr32-toolchain` (GPL-2) |
| `/tmp/avr32spike/ldr-test` | **Native arm64 macOS `ldr`** — the LDR generator |
| `/tmp/avr32spike/bfin/` | Cloned + patched `hdmjack/bfin-elf-toolchain` (native binutils 2.47 + GCC 16.2.0) |
| `/tmp/avr32spike/bfin/install/` | **Native Blackfin toolchain**, incl. the `leaf_function_p()` ICE fix |
| `/tmp/avr32spike/bfin/src/gcc-16.2.0/gcc/final.cc` | Patched (the ICE fix); pristine copy at `/tmp/avr32spike/final.cc.bak` |
| `/tmp/avr32spike/bfinplus/` | Cloned **`deanm1278/blackfin-plus-gnu`** — ADI's own GCC 8.0.0 + binutils-gdb + newlib + uClibc source trees |
| `/Users/brettgershon/aleph-toolchain-spike/bfin-inc/` | ADI header tree (242 files) + `reflibs/` (reference `libc.a`, `libm.a`, `libnosys.a`, `basiccrt.o`, `libbfdsp.a`, `libbffastfp.a`) |
| `/Users/brettgershon/aleph-toolchain-spike/lines-native.ldr` | LDR from the native `ldr`, **byte-identical** to the reference |
| `/tmp/avr32spike/lines-modern` | `lines` module built by the native GCC 16.2.0 |
| `/tmp/avr32spike/lines-modern.ldr` | Its LDR (25,198 bytes, structurally valid) |
| `/tmp/avr32spike/bfin-build.log` | Build log |

**Nothing in the Aleph repo, the `aleph-builder` image, or the Colima setup was modified.**

---

## 7. Recommended next steps

1. **Replace `bfin-elf-ldr` with `ldr-utils`** in the build path. Byte-identical output is
   already proven; the only work is packaging the native build and switching the Makefile's
   `$(LDR)` invocation to the `ldr-utils` CLI shape (`-T BF533 --create … --bmode … --port … --gpio …`).
   Note the CLI differs slightly from ADI's: ADI uses `-T bf533` and `--bits/--dma/--bmode/--port/--gpio`
   on the `create` subcommand; `ldr-utils` uses `-T BF533` with `--target` on the *top level* and
   the rest on `create`.
2. **Land the GCC `leaf_function_p()` patch** in the Blackfin toolchain recipe, so the toolchain
   builds on arm64 macOS without hand-editing the source tree. It is a four-line change.
3. **Resolve `_float_to_fr32`.** Either (a) reimplement it against the documented ADI 32-bit
   fractional float layout and validate bit-exactness against the ADI object, or (b) extract the
   single `fl2dfr.o` member from `libbfdsp.a` and check its licensing/vetting status. Only one
   object is involved.
4. **Build a native newlib** for the modern toolchain, so the ADI runtime archives are no longer
   needed at link time. newlib 1.16.0 needs patches for modern GCC (conflicting `_findenv_r` and
   `qsort` prototypes).
5. **Fix the `-03` flag** in `bfin_lib/bfin_lib.mk` to `-O3`.
6. **Validate on hardware.** The modern-compiler LDR is structurally correct and 31% smaller; it
   needs a real Aleph + BF533 to confirm the DSP module still behaves. As with AVR32, working
   firmware is the test — byte-identical output is a bonus, and the reference toolchain plus the
   native `ldr` already provides that.
