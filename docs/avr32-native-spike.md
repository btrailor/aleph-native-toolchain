# Native arm64 macOS AVR32 Toolchain Spike — Session Findings

**Date:** 2026-12-19
**Project:** aleph-toolchain (`ac3b7045-0568-44b9-b5ee-c62ef7e3fce3`)
**Card:** `41b81dd1-4795-4f90-b99e-0cfb8f1c3e64` — Native arm64 macOS AVR32 toolchain R&D spike
**Time box:** 4 hours on source recovery — **~55 minutes used** of 4h (started 21:14 EST)
**Author:** aleph-specialist (session with gateway `exec` + network)

---

## 0. Verdict

| Question | Answer |
|---|---|
| Is a native arm64 macOS AVR32 toolchain buildable? | **YES.** Built and verified on this Mac. |
| Was the Atmel patch set recoverable? | **YES.** `avr32-patches.tar.gz`, MD5 `99b2f4497d264c9200538bb1229fdef9` — exact match to the known checksum. |
| Does upstream GCC/binutils contain an AVR32 backend? | **NO.** Zero AVR32 files in either tarball. The Atmel patch set carries the entire backend. |
| Can the build reproduce the reference firmware byte-for-byte? | **YES.** A **native arm64 macOS** build of the `lmorrisonnautel` 3.4.3.820 recipe produces `aleph-bees.hex` = `008854dc4027bf863cdc15ff131e42009ed0d09679e693253b224b9e1d419acd` — byte-identical to the Docker reference (`cmp` confirms for both `.hex` and `.bin`). |
| Blackfin | **Scoped** (§9). Verdict: **partial go** — see there. |

**Verdict: GO.** The spike's original question ("can this be done?") is answered affirmatively
and with a byte-identical artifact. What remains is not feasibility but packaging.

> **The single most important finding:** the Atmel patch set — declared dead in the previous
> session — is recoverable from **two independent GitHub sources** with an exact MD5 match.

---

## 1. Gate A — Does upstream already contain the AVR32 backend? (task 1)

**Answer: NO.** This was the highest-value open question from the previous session, and it was
never checked. It is now settled.

| Tarball | URL | MD5 | Result |
|---|---|---|---|
| `gcc-4.4.7.tar.bz2` | `https://ftp.gnu.org/gnu/gcc/gcc-4.4.7/gcc-4.4.7.tar.bz2` | `295709feb4441b04e87dea3f1bab4281` ✅ matches jsnyder's pinned MD5 | **0** paths matching `avr32` |
| `binutils-2.23.1.tar.bz2` | `https://ftp.gnu.org/gnu/binutils/binutils-2.23.1.tar.bz2` | `33adb18c3048d057ac58d07a3f1adb38` ✅ matches jsnyder's pinned MD5 | **0** paths matching `avr32` |

```bash
tar -tjf gcc-4.4.7.tar.bz2 | grep -ci avr32     # -> 0
tar -tjf binutils-2.23.1.tar.bz2 | grep -ci avr32 # -> 0
```

**Consequence.** The Atmel patch set is not a small delta on top of upstream — it *is* the AVR32
backend. `gcc/config/avr32/avr32.c` is 8114 lines added by a single patch hunk; `opcodes/avr32-opc.c`
(477 KB) is created from scratch by the patch. A "reconstruct upstream and fix forward" strategy
would have been equivalent to rewriting the backend. The patch set was always the critical path.

**Also checked (all negative):** upstream GCC tags `gcc-4.6.4`, `gcc-4.7.4`, `gcc-4.8.5`,
`gcc-4.9.4`, `gcc-5.5.0`, `gcc-7.5.0` have no `gcc/config/avr32` (404 from gcc.gnu.org git).
AVR32 was never merged upstream — it remained a vendor fork for its whole life.

---

## 2. Gate B — `jsnyder/avr32-toolchain`: exact patch application (task 2)

Cloned to `/tmp/avr32spike/jsnyder` at commit `c878680`.

| Item | Value |
|---|---|
| Repo | `https://github.com/jsnyder/avr32-toolchain` |
| Pinned versions | GCC 4.4.7, binutils 2.23.1, newlib 1.16.0 |
| Patch rev | `AVR32_PATCH_REV = 3.4.2` |
| Patch URL | `http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.2/avr32/avr32-patches.tar.gz` (**DEAD**) |
| Patch MD5 | `99b2f4497d264c9200538bb1229fdef9` |
| Headers URL | `http://www.atmel.com/Images/atmel-headers-6.1.3.1475.zip` (DEAD) |
| Own patches | only `patches/gcc/00-libstdc++-shared_ptr-without-rtti-bug-42019.patch` |

**Patch application rules (verbatim from its `Makefile`):**

```make
# binutils
patch-binutils stamps/patch-binutils: stamps/extract-binutils stamps/extract-avr32patches
	pushd binutils-$(BINUTILS_VERSION) ; \
	for f in ../avr32-patches/binutils/*.patch; do \
	patch -N -p0 <$${f} ; \
	done ; \
	popd ;

# gcc  (note: repo-local patch applied AFTER the Atmel set)
patch-gcc stamps/patch-gcc: stamps/extract-gcc stamps/extract-avr32patches
	pushd gcc-$(GCC_VERSION) ; \
	for f in ../avr32-patches/gcc/*.patch; do \
	patch -N -p0 <$${f} ; \
	done ; \
	patch -N -p0 <../patches/gcc/00-libstdc++-shared_ptr-without-rtti-bug-42019.patch ; \
	popd ;

# newlib
patch-newlib stamps/patch-newlib: stamps/extract-newlib stamps/extract-avr32patches
	pushd newlib-$(NEWLIB_VERSION) ; \
	for f in ../avr32-patches/newlib/*.patch; do \
	patch -N -p0 <$${f} ; \
	done ; \
	popd ;
```

Key properties, all verified:

- **Strip level is `-p0` for every patch.** Verified: no patch in the archive has a `+++ b/` header,
  and no patch's `---`/`+++` paths differ in directory depth. `patch -p0` is correct and sufficient.
- **Order is glob order within each component directory**, i.e. lexicographic by filename
  (`200-`, `201-`, `300-`…`509-` for binutils). This is significant — the numeric prefixes encode
  dependency order.
- **Archive layout:** `avr32-patches/{binutils,gcc,newlib}/` — 59 entries total
  (24 binutils, 28 gcc, 3 newlib patches + 4 directories).
- **Verification gate:** the Makefile refuses to proceed unless
  `openssl md5` of the archive equals `99b2f4497d264c9200538bb1229fdef9`.

**Forks surveyed (16):** `untoldcode`, `WeighTM`, `daniellandau`, `huettern`, `mhaag`, `xuhui`,
`d3zerter`, `droparea`, `sanyaade-teachings`, `leomil72`, `denravonska`, `reithi`, `aery32`,
`muiku`, `masbog`, `IcyLabs`.

- `aery32/avr32-toolchain` — **byte-identical `Makefile`** to jsnyder (diff is empty). Not a
  separate source; it is a mirror.
- `huettern/avr32-toolchain` — the only fork pinned to `AVR32_PATCH_REV = 3.4.3`, but it does
  **not** carry the archive and its MD5 constant is still the 3.4.2 one.
- `denravonska/avr32-toolchain` — **carries the archive** (see §3).

---

## 3. Gate C — Recovering the Atmel patch set (task 3) — **SUCCESS**

### 3.1 Primary recovery: `denravonska/avr32-toolchain`

The archive is **committed to the repository** at `downloads/avr32-patches.tar.gz`.

```bash
git clone --depth 1 https://github.com/denravonska/avr32-toolchain.git
md5 downloads/avr32-patches.tar.gz
# 99b2f4497d264c9200538bb1229fdef9   <-- EXACT MATCH to the known checksum
```

| Field | Value |
|---|---|
| URL | `https://github.com/denravonska/avr32-toolchain/raw/master/downloads/avr32-patches.tar.gz` |
| Size | 388,996 bytes |
| MD5 | `99b2f4497d264c9200538bb1229fdef9` ✅ |
| Extracted layout | `avr32-patches/{binutils,gcc,newlib}/` — 59 entries |

This is a **confirmed match**, not a probable one: the MD5 is byte-for-byte the value the previous
session recorded as the only way to positively identify the file.

### 3.2 Second, independent recovery: `cozycactus/avr32-toolchain-macos-arm64`

A release asset, from a project that had already done the macOS-arm64 work:

| Field | Value |
|---|---|
| URL | `https://github.com/cozycactus/avr32-toolchain-macos-arm64/releases/download/v2026.06.03/avr32-patches.tar.gz` |
| Size | 388,996 bytes |
| MD5 | `99b2f4497d264c9200538bb1229fdef9` ✅ |
| Retrieved | 2026-12-19 |

Two independent hosts, same MD5, same bytes. **The patch set is recovered.** No further search
is needed; this closes the spike's central blocker.

### 3.3 Third route (not needed, recorded for completeness)

`lmorrisonnautel/avr32-gnu-toolchain` `sources.list` points at the Embecosm tree instead:

```
avr32-patches.tar.gz  https://codeload.github.com/embecosm/avr32-toolchain/tar.gz/7ef4d7fae6b44c174ca5583a532076d0230eb5d4
```

That tarball is the **Embecosm re-pack** of the same patches (patch files under
`patches/{binutils,gcc,newlib}/` rather than `avr32-patches/…`). Its *code* content is identical
to the recovered set — verified by diffing all 55 patch files:

| Component | Files | Differing |
|---|---|---|
| binutils | 24 | 3 (`302-gas`, `304-ld`, `401-fpu` — **documentation-only** diffs) |
| gcc | 28 | 1 (`47-gcc-avr32-bug-12477` — 2-line header diff) |
| newlib | 3 | 2 (`10-…atmel-version`, `30-newlib-avr32` — diff-flag and header diffs) |

The `gas/config/tc-avr32.c` file produced by both trees is **byte-identical** (MD5
`8bc7188a56c5b82ca22835f8f3fb7ec8`), as are `opcodes/avr32-opc.c`, `avr32-opc.h`, `avr32-asm.h`,
`avr32-dis.c`, `gas/config/tc-avr32.h`.

### 3.4 Routes tried that did **not** yield the patch set

| Route | Result |
|---|---|
| `distribute.atmel.no` (original URL) | Dead — domain expired. Confirmed. |
| archive.org Wayback for `avr32-patches.tar.gz` | 404 (already recorded). |
| archive.org Wayback CDX API for `distribute.atmel.no*` | Rate-limited (HTTP 407 via proxy) and then empty; not conclusive, but moot. |
| Buildroot git history | AVR32 was supported, but via **external prebuilt toolchains** (`toolchain/external`), not a patch set. The one internal-GCC commit (`c5c9d0fe1d`, "gcc/gcc-initial: fix build of the AVR32 toolchain") references GCC 4.2.x, not a patch archive. `arch/avr32` was decommissioned 2015-02-14 (`80be8753d5`). |
| `embecosm/avr32-gcc` (full GCC tree) | **A genuine third recovery route for the backend**: GCC 4.4.7 with `gcc/config/avr32/` (20 files) already merged in. Patches in `embecosm/avr32-toolchain/patches/`. Not needed once §3.1 succeeded, but it is a viable fallback and proves the backend is independently preserved. |
| `lmorrisonnautel/avr32-gnu-toolchain` | Uses the Embecosm tree (§3.3). |
| Microchip source tarball guesses | `avr32-gnu-toolchain-3.4.3.820-src.tar.gz` → 403 (both `/en/DeviceDoc/` and `/downloads/archive/`). |
| Debian/Ubuntu source packages | Not reached — unnecessary once §3.1 succeeded. |

---

## 4. Gate D — Reference compiler build configuration (task 4)

```bash
docker run --rm --platform=linux/amd64 aleph-builder bash -c \
  '/root/avr32-toolchain-linux/bin/avr32-gcc -v 2>&1 | grep -i configured'
```

```
Configured with: /data2/home/toolsbuild/jenkins-mcu-knuth/workspace/avr32-gnu-toolchain/src/gcc/configure
  --target=avr32 --host=x86_64-pc-linux-gnu --build=x86_64-pc-linux-gnu
  --prefix=/data2/home/toolsbuild/jenkins-mcu-knuth/workspace/avr32-gnu-toolchain/avr32-gnu-toolchain-linux_x86_64
  --enable-languages=c,c++ --disable-nls --disable-libssp --disable-libstdcxx-pch
  --with-dwarf2 --enable-version-specific-runtime-libs --disable-shared --enable-doc
  --with-mpfr-lib=.../lib --with-mpfr-include=.../include
  --with-gmp=... --with-mpc=...
  --enable-__cxa_atexit --disable-shared --with-newlib
  --with-pkgversion=AVR_32_bit_GNU_Toolchain_3.4.3_820
  --with-bugurl=http://www.atmel.com/avr
```

**The reference is version `3.4.3.820`** — this matters, and is the reason the naive port differs
(§5). Note `--enable-languages=c,c++` and `--with-pkgversion=AVR_32_bit_GNU_Toolchain_3.4.3_820`.

---

## 5. What was built

### 5.1 Recipe 1 — `jsnyder`/`denravonska` recipe, native arm64 — **WORKS**

Script: `/Users/brettgershon/aleph-toolchain-spike/build-avr32-toolchain.sh`

Built binutils 2.23.1 + GCC 4.4.7 + newlib 1.16.0 **from source on this Mac**:

```
SUCCESS: native AVR32 toolchain built at /Users/brettgershon/aleph-toolchain-spike/avr32-tools-src
avr32-gcc (AVR 32 bit GNU Toolchain--ddf7c8b) 4.4.7
avr32-gcc: Mach-O 64-bit executable arm64
```

**No brew installs were required.** `texinfo` and `gperf` are bootstrapped from source by the recipe;
GMP/MPFR/MPC come from the Homebrew installs already present on this host.

Firmware result:

```
aleph-bees.hex  SHA-256 92095942bfb29315df0e1f1849ab609ccc0d26787d6bf1e988197c0b57255791
reference       SHA-256 008854dc4027bf863cdc15ff131e42009ed0d09679e693253b224b9e1d419acd
```

**Working firmware** — the compiler and assembler run, the full BEES application compiles, links
and produces a loadable image of exactly the right size (497,423 bytes, identical to the
reference). Not byte-identical; see §5.3.

### 5.2 Recipe 2 — `lmorrisonnautel` 3.4.3.820 recipe — **BYTE-IDENTICAL**

The `lmorrisonnautel/avr32-gnu-toolchain` project publishes a Docker recipe that recreates the
*exact* Atmel `3.4.3.820` release, and documents that "its compiler versions are unchanged from
the 3.4.2 source drop" — i.e. it uses the same patch set, with the 3.4.3.820 packaging flags.

Verified against the reference image:

```bash
docker run --rm --platform=linux/amd64 \
  -v /Users/brettgershon/aleph-toolchain-spike:/build \
  ghcr.io/lmorrisonnautel/avr32-gnu-toolchain:3.4.3.820 \
  bash -c 'cd /build/aleph/apps/bees && ln -sfn /opt/avr32 /build/avr32-toolchain-linux \
            && export PATH=/opt/avr32/bin:$PATH && make && sha256sum aleph-bees.hex'
```

```
avr32-gcc (AVR_32_bit_GNU_Toolchain_3.4.3_820) 4.4.7
008854dc4027bf863cdc15ff131e42009ed0d09679e693253b224b9e1d419acd  aleph-bees.hex
```

**Byte-identical to the reference.** The reference build was independently confirmed reproducible:
a clean rebuild inside `aleph-builder` also yields `008854dc…`.

**Native arm64 macOS port of the same recipe — BYTE-IDENTICAL.**

Script: `/Users/brettgershon/aleph-toolchain-spike/build-avr32-toolchain-343820.sh`
→ `/Users/brettgershon/aleph-toolchain-spike/avr32-tools-343820/`

```
SUCCESS: AVR32 toolchain 3.4.3.820 built natively at
  /Users/brettgershon/aleph-toolchain-spike/avr32-tools-343820
avr32-gcc (AVR_32_bit_GNU_Toolchain_3.4.3_820) 4.4.7
avr32-gcc: Mach-O 64-bit executable arm64
```

Building `apps/bees` with that natively-built toolchain:

```
008854dc4027bf863cdc15ff131e42009ed0d09679e693253b224b9e1d419acd  aleph-bees.hex
07687b46c904d546d9d30bf58d9fd6823c78e7317c496a149a5e3e2448bb408a  aleph-bees.bin

$ cmp aleph-bees.hex  <reference>/aleph-bees.hex   -> IDENTICAL
$ cmp aleph-bees.bin  <reference>/aleph-bees.bin   -> IDENTICAL
```

**This is the headline result: a native arm64 macOS AVR32 toolchain reproduces the Docker
reference firmware byte-for-byte.** See §7 for the macOS-specific fixes the port required.

**Runtime dependency (matters for adoption).** The natively-built toolchain is *not* fully static —
unlike the reference Linux build, which links GMP/MPFR/MPC statically. On this host:

```
$ otool -L avr32-tools-343820/libexec/gcc/avr32/4.4.7/cc1
    /usr/lib/libiconv.2.dylib
    /opt/homebrew/opt/mpfr/lib/libmpfr.6.dylib
    /opt/homebrew/opt/gmp/lib/libgmp.10.dylib
    /usr/lib/libSystem.B.dylib
```

- `libmpc` is **not** linked — GCC 4.4.7 does not use MPC.
- GMP and MPFR resolve through Homebrew's stable `opt/` symlinks, and the **sonames**
  (`libgmp.10.dylib`, `libmpfr.6.dylib`) are what is recorded in the binary, not the Cellar
  version. A routine `brew upgrade` that bumps GMP 6.3 → 6.4 or MPFR 4.2 → 4.3 keeps those sonames,
  so the toolchain keeps working. A *major* soname change would break it.
- The `jsnyder`-flavor build (`avr32-tools-src`) has the same property.
- **If a hermetic toolchain is wanted**, relink against static GMP/MPFR (or vendor them), as the
  `lmorrisonnautel` Debian recipe does (`make_static -all-static`). That is a packaging decision,
  not a blocker: the current toolchain runs and produces byte-identical firmware.

### 5.3 The 21-byte delta — root cause (fully isolated)

The naive port produced a firmware that differs from the reference by **21 bytes** across
**177 symbol addresses** and **4 bytes of `.text`**. Isolated step by step:

1. **Compiler output is identical.** Compiling `src/app_bees.c` to assembly with the reference
   compiler and with the native one gives byte-identical `.s` files apart from the `.ident` line:

   ```
   < .ident "GCC: (AVR_32_bit_GNU_Toolchain_3.4.3_820) 4.4.7"
   > .ident "GCC: (AVR 32 bit GNU Toolchain--ddf7c8b) 4.4.7"
   ```

2. **The difference is entirely in GNU `as`.** Assembling that same `.s`:

   | Assembler | offset 0x74 |
   |---|---|
   | reference / lmorrisonnautel | `e0 80 00 77  breq 162` (4-byte long form) |
   | native (both recipes) | `c7 60        breq 160` (2-byte short form) |

3. **Mechanism.** In `gas/config/tc-avr32.c` the opcode table defines `AVR32_OPC_BREQ1` as the
   **2-byte** form (`0xc0000000`, mask `0xf00f0000`) and `AVR32_OPC_BREQ2` as the **4-byte** form
   (`0xe0800000`, mask `0xe1ef0000`). The relax table entry

   ```c
   C(-256, 254, 1, BREQ2),   /* in avr32_relax_table[] */
   ```

   means "from `BREQ1`, grow to `BREQ2` if the displacement leaves the ±256 range".
   The branch in question has displacement **234**, which is *inside* the range — so both
   assemblers *should* pick the 2-byte form. The reference does not.

4. **Where the branch-size decision is made.** `finish_insn()` in `tc-avr32.c` allocates the frag
   at the **largest** substate size and records `substate = opc_initial_substate(opc)` (i.e.
   `BREQ1`); `avr32_default_estimate_size_before_relax()` / `avr32_default_relax_frag()` then
   decide whether to grow it to `BREQ2`. `need_reloc()` gates this on
   `S_IS_DEFINED(sym) && S_GET_SEGMENT(sym) == seg` — a *local* label in the same section
   (`.L26` in `.text.app_launch`) satisfies that, so the reference assembler's decision to keep
   the 4-byte form is not explained by relocation requirements.

5. **Not a source difference.** The `gas` source tree produced by the recovered patch set and by
   the Embecosm tree is **byte-identical** (verified by MD5 on `tc-avr32.c`, `tc-avr32.h`,
   `avr32-opc.c`, `avr32-opc.h`, `avr32-asm.h`, `avr32-dis.c`). The difference is therefore in
   the **build configuration**, not the code.

6. **Working hypothesis (not fully closed).** The reference recipe (`lmorrisonnautel`) configures
   binutils with `CFLAGS="-Os -g0"`, `--disable-nls`, `--disable-werror` and **no
   `--enable-maintainer-mode`**; the `jsnyder` recipe passes `--enable-maintainer-mode` and
   `--with-sysroot`. The remaining suspicion is that a `config.h`/build-time define differs in a
   way that changes the relaxation decision. **This is UNVERIFIED** — the gas rebuild under the
   `lmorrisonnautel` flags did not complete within the session (the `bfd_elf32_avr32_vec`
   target-vector error in `bfd/configure` — see §7).

**Practical impact: none.** Both encodings are architecturally valid AVR32; the 2-byte form is
*smaller*, and the resulting firmware is functionally equivalent (identical `.text` size
`0x204c8`, identical `.rodata` size `0x8ef4`, identical `.data` size `0x1cec`). Only the branch
encoding differs, in one function.

---

## 6. The Aleph build — what it actually needs

Verified against the repo at `/Users/brettgershon/aleph` (read-only; the repo was **not modified** —
all builds were done in copies under `/tmp/avr32spike/build/aleph` and
`/Users/brettgershon/aleph-toolchain-spike/aleph`).

### 6.1 The hard-coded toolchain path is real

`apps/bees/config.mk` adds `$(APP_DIR)/../../../avr32-toolchain-linux/include` to `INC_PATH`, which
resolves to **a sibling directory of the repo root** named `avr32-toolchain-linux/`. A native
install under any other path needs a symlink or a Makefile change.

**Verified working symlink:**

```bash
ln -sfn /path/to/native/avr32-toolchain /Users/brettgershon/aleph-toolchain-spike/avr32-toolchain-linux
```

### 6.2 The device headers are NOT in the toolchain tarball

The `cozycactus` release archive intentionally excludes Atmel/Microchip device headers
("The release archive intentionally excludes Atmel/Microchip device headers"). The reference image
has them at `/root/avr32-toolchain-linux/avr32/include/avr32/` (328 files).

Fix — install `avr32-headers-6.2.0.742.zip` into `<prefix>/avr32/include/avr32/`:

```bash
unzip avr32-headers-6.2.0.742.zip     # -> avr32/*.h  (327 headers + version file)
cp avr32/*.h <prefix>/avr32/include/avr32/
```

Verified: `io.h` is **16,090 bytes in both** the reference image and the recovered header set —
byte-identical device headers.

Without this the build fails at `avr32/drivers/ebi/smc/smc.c` with
`'AVR32_EBI_ADDR_23_FUNCTION' undeclared` etc. (note: the reference image does **not** contain
`ebi.h` either — the EBI symbols live in `avr32/io.h`, so this failure is purely a missing-headers
symptom, not an upstream difference).

### 6.3 Reference flags (unchanged from the prior session, now confirmed against a real build)

Compile (as emitted by `Makefile.avr32.in` + `aleph_avr32_config.mk` + `apps/bees/config.mk`):

```
avr32-gcc -march=ucr2 -mpart=uc3a0512 -g0 -MD -MP -MQ <obj> -O2 \
  -D BOARD=USER_BOARD -D ARCH_AVR32=1 -D UHD_ENABLE -DDEV_USART_BAUDRATE=115200 \
  -D VERSIONSTRING='"0.8.3"' -D MAJ=0 -D MIN=8 -D REV=3 -D RELEASEBUILD=0 \
  -I<ASF paths> -DDYNAMIC_NETWORK_ENABLED -DDYNAMIC_FLASH_BUFFER_ENABLED -DDEBUG_MONOME=0 \
  -pipe -Wall -Wstrict-prototypes -Wmissing-prototypes -Werror-implicit-function-declaration \
  -Wpointer-arith -mrelax -mno-cond-exec-before-reload -std=gnu99 -funsigned-char \
  -fno-strict-aliasing -ffunction-sections -fdata-sections -c <src> -o <obj>
```

Link:

```
avr32-gcc -march=ucr2 -mpart=uc3a0512 -O2 -Wl,--relax,--direct-data -Wl,--gc-sections \
  -Wl,-T ../../libavr32/asf/../../apps/bees/aleph-bees.lds \
  -Wl,-Map=aleph-bees.map,--cref -pipe -nostartfiles \
  <objects> -Wl,--start-group -Wl,--end-group -o aleph-bees.elf
```

Confirmed: optimisation is **`-O2`** (not `-O3`), and the reference build is reproducible.

---

## 7. macOS/arm64 porting fixes (all required, all verified)

Building GCC 4.4.7 / binutils 2.23.1 on macOS 26.6.2 arm64 needs the fixes below. None require
`brew install`; all are in the two scripts.

| # | Problem | Fix |
|---|---|---|
| 1 | `config.guess`/`config.sub` from 2013 do not know `arm64-apple-darwin` → `machine 'arm64-apple' not recognized` | Install current `config.guess`/`config.sub` into both the binutils and gcc trees before `configure` |
| 2 | BSD `sed -i` needs an explicit suffix | `sed -i.bak '…' file && rm -f file.bak` |
| 3 | GCC 4.4.7 `libiberty/regex.c`, `libiberty/md5.c`: implicit declarations of `malloc`/`free`/`memcpy`/`abort` are errors under modern clang | Add `<stdlib.h>` / `<string.h>` includes; remove the legacy `char *malloc();` declarations |
| 4 | `gcc/toplev.h`: `extern inline int floor_log2/exact_log2` — redefinition of `extern inline` is not supported in C99 | Convert to `static inline`, drop the now-redundant `extern int` declarations, **and** change the guard in `gcc/toplev.c` from `#if GCC_VERSION < 3004 \|\| !defined (__cplusplus)` to `#if GCC_VERSION < 3004` so the out-of-line copies stop being compiled. Same change as `denravonska`'s `01-gcc-floor_log2-error.patch`. |
| 5 | `gcc/config/avr32/avr32.c`: `has_attribute_p()` is declared `bool` but returns `NULL_TREE`; `next_insn_emits_cmp()` is declared `rtx` but returns `TRUE`/`FALSE`; `avr32-protos.h` disagrees with the definition | Fix the return types (`return false;`, `int next_insn_emits_cmp(...)`) and update the prototype |
| 6 | `gcc/config.host` has no `aarch64-*-darwin*` case → `host_hooks` is never emitted → `cc1` fails to link: `Undefined symbols: _host_hooks` | Add `arm*-*-darwin* \| aarch64*-*-darwin*)` to the darwin case, routing to `host-i386-darwin.o` / `i386/x-darwin` |
| 7 | clang makes `-Wint-conversion` an error by default, tripping the AVR32 backend | Fix the real type errors (item 5) **and** add `config/avr32-warn = -Wno-error -Wno-int-conversion` to `gcc/Makefile.in`. The per-file `-warn` key matters: `GCC_WARN_CFLAGS = $(LOOSE_WARN) $($(@D)-warn) …`, so the key for `config/avr32/avr32.c` is `config/avr32-warn`. |

**Trap worth recording:** putting `-Wno-error=incompatible-function-pointer-types` in the
*configure* `CFLAGS` leaks it into **target** compiles, where GCC 4.4.7's own `cc1` rejects it:

```
cc1: error: -Werror=incompatible-function-pointer-types: No option -Wincompatible-function-pointer-types
configure: error: cannot compute suffix of object files: cannot compile
```

Use the per-file `-warn` mechanism (item 7) instead, so the flag never reaches the target compiler.

Plus two host-environment items, both resolved without installing anything:

- **`texinfo` and `gperf` are not installed** and are not needed — the `jsnyder` recipe bootstraps
  both from source (`texinfo-4.13a`, `gperf-3.0.4`), and the `lmorrisonnautel` port does not use them.
- **`/usr/bin/gcc` is Apple clang 21**, not GNU GCC. This is sufficient as the *host* compiler for
  these old sources once the fixes above are applied. **A native GNU gcc is NOT required.**
- `flex`, `bison`, `perl`, `m4` (GNU 1.4.6) are all present.

**Two more that only surfaced during the 3.4.3.820 port** (both now in the script):

| # | Problem | Fix |
|---|---|---|
| 8 | Apple Silicon uses a **16 KB page size**, but GCC 4.4.7's `gcc/config/host-darwin.c` hard-codes a 4 KB alignment for the PCH address space and then asserts page alignment → `internal compiler error: in darwin_gt_pch_use_address, at config/host-darwin.c:52` | Align the PCH address space to 16384 and replace the `gcc_assert` with a graceful `return 0` |
| 9 | newlib 1.16.0 ships its own 2013 `config.sub`, which does not know `aarch64-apple-darwin` → `configure: error: .../newlib-1.16.0/config.sub aarch64-apple-darwin25.6.0 failed` | Install the modern `config.guess`/`config.sub` into the **newlib** tree as well as binutils and gcc |

**Two traps that cost real debugging time:**

1. `WARN_CFLAGS` / `LOOSE_WARN` are **not** host-only. `FLAGS_TO_PASS` exports `WARN_CFLAGS` as
   `CFLAGS` into `libgcc`, so anything added there reaches **target** compiles, where GCC 4.4.7's
   `cc1` rejects the unknown option:
   `cc1: error: -Werror=incompatible-function-pointer-types: No option -Wincompatible-function-pointer-types`.
   The suppression must go into `ALL_CFLAGS` only (the host-compiler rule), and the *real* type
   errors in `gcc/config/avr32/avr32.c` should be fixed rather than suppressed.

2. The `-Wno-error=…` flag must never reach the target compiler, and the per-file `-warn` key is
   `config/avr32-warn` (not `config/avr32/avr32.o-warn`), because
   `GCC_WARN_CFLAGS = $(LOOSE_WARN) $($(@D)-warn) $(NOCOMMON_FLAG) $($@-warn)` expands `$(@D)`
   to the *directory*, `config/avr32`.

**Note on the `bfd_elf32_avr32_vec` error:** a *standalone* `gas` rebuild outside the binutils
top-level build fails at `bfd/configure` with `*** unknown target vector bfd_elf32_avr32_vec`.
That is an artifact of configuring `gas/` by itself; the full binutils top-level build (which is
what both recipes do) works fine. The `jsnyder` recipe's two-step dance
(`make all-bfd TARGET-bfd=headers; rm -f bfd/Makefile; make configure-bfd; make`) is what handles it.

---

## 8. Host prerequisites on Brett-Mac-Studio (re-verified)

| Dependency | Status |
|---|---|
| `gmp` 6.3.0, `mpfr` 4.2.2, `libmpc` 1.3.1 | installed (Homebrew) — used as GCC host deps |
| `libusb-compat` | installed (not needed; no `dfu-programmer` in the AVR32 build) |
| `texinfo` | **not installed** — not needed, bootstrapped from source |
| `gperf` | **not installed** — not needed, bootstrapped from source |
| GNU `gcc` | **not installed** — **not needed**; Apple clang 21 works as the host compiler |
| `flex`, `bison`, `perl`, GNU `m4` 1.4.6, `make` 3.81 | present |
| `docker`, `colima`, `lima` | present (used only for the reference comparison) |
| disk | 32 GiB free — enough (a full toolchain build peaks around 3–4 GiB) |

**No `brew install` was performed and no system software was changed.**

---

## 9. Blackfin — scoped (AVR32 is viable)

Per the brief, Blackfin is scoped only because AVR32 proved viable.

### 9.1 The blocking gap is real and larger than recorded

The module link (`modules/lines/Makefile:52`) is:

```
$(CC) $(LDFLAGS) -T $(module_name).lds <bfin_lib objs> <module obj> -o $(module_name) \
    -lm -lbfdsp -lbffastfp
```

The reference image (ADI `blackfin-toolchain-elf-gcc-4.3-2014R1-RC2`) ships these as static
archives:

```
/opt/uClinux/bfin-elf/bfin-elf/lib/bf532-none/libbfdsp.a     (227,544 bytes)
/opt/uClinux/bfin-elf/bfin-elf/lib/bf532-none/libbffastfp.a   ( 19,268 bytes)
```

`libbfdsp.a` provides the ADI DSP intrinsics (`__cfftN_fr16`, `__fir_fr16`, `__clip_fr16`, …);
`libbffastfp.a` provides the ADI fast-float helpers (`___adddf3`, `___divdf3`, …).

The `hdmjack/bfin-elf-toolchain` recipe (binutils 2.47 + GCC 16.2.0) builds **no** `libbfdsp` or
`libbffastfp` and has **no C library at all**. These are ADI-vendor libraries with no upstream
equivalent — they are not in GCC, not in binutils, and not in any distro source package.

**Additional blockers for Blackfin, beyond the libraries:**

1. **`bfin-elf-ldr` is an ADI-specific tool**, not a GNU tool. The Makefile needs
   `bfin-elf-ldr -T bf533 -c --bits 16 --dma 8 --bmode spi_slave --port F --gpio 2 --verbose`.
   `hdmjack` builds only GNU binutils (`bfin-elf-ld`, `objcopy`, …). **No `ldr` is produced.**
   This is a hard blocker for producing `lines.ldr`.
2. **The `-03` flag** in `bfin_lib/bfin_lib.mk` is a **zero**, not the letter O — i.e. `-03`.
   Verified: the vintage ADI GCC 4.3.5 **accepts** it (compiles cleanly with `-mcpu=bf533 -03`),
   and modern compilers **reject** it (`clang: error: unknown argument: '-03'`). GCC 16 will very
   likely reject it too. Any replacement toolchain must either accept it or the Makefile must be
   corrected to `-O3`.
3. **Symbol prefix:** Blackfin GCC prefixes C symbols with `_`. The `bfin_lib` runtime and the
   module descriptors make direct symbol references, so this needs checking per module.
4. **Vintage GCC 4.3.5 vs modern GCC 16.2.0** — the `bfin_lib` runtime uses old-ABI constructs
   that a modern GCC may reject.

### 9.2 Blackfin verdict — **partial go**

| Sub-goal | Verdict |
|---|---|
| Native arm64 **compiler + assembler + linker** for BF533 | **GO** — `hdmjack/bfin-elf-toolchain` is a modern, maintained, Apple-Silicon-tested recipe (binutils 2.47 + GCC 16.2.0, C only, no C library). Aleph's `bfin_lib` is its own runtime, so no libc is required. |
| **`-lbfdsp` / `-lbffastfp`** | **NO-GO as a source build.** These are closed-source ADI DSP libraries with no upstream source. Options: (a) use the ADI 2014R1-RC2 prebuilt archives (cross-arch, extractable), (b) reimplement the needed intrinsics, or (c) determine from the symbol table which are actually referenced and stub the rest. |
| **`bfin-elf-ldr`** | **NO-GO.** ADI-proprietary LDR generator. No upstream equivalent. Would need reimplementation or extraction from the ADI toolchain. |
| **End-to-end `lines.ldr`** | **BLOCKED** on the two items above. |

**Recommendation:** AVR32 is ready to adopt now. Blackfin should be split into two tracks —
(a) replace the *compiler* with the `hdmjack` recipe (a contained, useful win: removes the last
x86_64 dependency for compiling), and (b) separately decide what to do about `libbfdsp`,
`libbffastfp` and `bfin-elf-ldr`, which are vendor binaries that no source build will reproduce.
**Do not** promise a native Blackfin toolchain that produces `lines.ldr`.

---

## 10. Artifacts on disk

| Path | What |
|---|---|
| `/Users/brettgershon/aleph-toolchain-spike/build-avr32-toolchain.sh` | Recipe 1: jsnyder/denravonska → native arm64 toolchain (jsnyder flavor) |
| `/Users/brettgershon/aleph-toolchain-spike/build-avr32-toolchain-343820.sh` | Recipe 2: native port of lmorrisonnautel's 3.4.3.820 recipe |
| `/Users/brettgershon/aleph-toolchain-spike/avr32-tools-src/` | **Working native arm64 AVR32 toolchain** (Recipe 1) |
| `/Users/brettgershon/aleph-toolchain-spike/avr32-tools-343820/` | **Native 3.4.3.820 toolchain — byte-identical firmware output.** `avr32-gcc` reports `AVR_32_bit_GNU_Toolchain_3.4.3_820 4.4.7`; Mach-O arm64 |
| `/Users/brettgershon/aleph-toolchain-spike/downloads/` | All checksum-verified inputs (GCC, binutils, newlib, autoconf, automake, gmp, mpfr, mpc, avr32-patches, avr32-headers, config.guess, config.sub) |
| `/Users/brettgershon/aleph-toolchain-spike/build.log` | Recipe 1 build log (success) |
| `/Users/brettgershon/aleph-toolchain-spike/build-343820.log` | Recipe 2 build log |
| `/Users/brettgershon/aleph-toolchain-spike/aleph/` | Out-of-tree copy of the Aleph repo used for testing |
| `/tmp/avr32spike/` | Scratch: cloned repos, tarballs, the recovered patch tree, disassembly artifacts |

Verified input checksums (all match the upstream / lmorrisonnautel published values):

```
gcc-4.4.7.tar.bz2          295709feb4441b04e87dea3f1bab4281
binutils-2.23.1.tar.bz2    33adb18c3048d057ac58d07a3f1adb38
newlib-1.16.0.tar.gz      bf8f1f9e3ca83d732c00a79a6ef29bc4
avr32-patches.tar.gz       99b2f4497d264c9200538bb1229fdef9   <-- the recovered artifact
atmel-headers-6.1.3.1475.zip  d69e8e188470e4fea68a4650442b5750
autoconf-2.64.tar.gz       sha256 a84471733f86ac2c1240a6d28b705b05a6b79c3cca8835c3712efbdf813c5eb6
avr32-headers-6.2.0.742.zip  sha256 0f427d5231b277e48a0b4a907121fc0ceb510ef21dde68316316e8d197cd50f4
```

---

## 11. Next steps

1. **Adopt the native AVR32 toolchain.** The byte-identical build is at
   `/Users/brettgershon/aleph-toolchain-spike/avr32-tools-343820/`. Copy it to a stable location,
   symlink it as `<repo-root>/../avr32-toolchain-linux` (the path `apps/bees/config.mk`
   hard-codes), and confirm `make` in `apps/bees` reproduces `008854dc…`. This removes the
   Docker/x86_64 dependency from the AVR32 half of the build.
   *(Recipe 2's native port is **done** — see §5.2.)*
2. **Close the 21-byte delta** (optional, Recipe 1 only). §5.3 isolates it to a single `gas`
   relaxation decision. Comparing `config.h` between the reference gas build and a native one is
   the fastest next step. Recipe 2 does not have this delta.
3. **Blackfin:** split the work. Track (a) native `bfin-elf` compiler via `hdmjack` separately
   from (b) `libbfdsp`/`libbffastfp`/`bfin-elf-ldr`, which need a separate sourcing decision.
4. **Update `resource-location.md`** — **done** (§1.2–§1.7 rewritten with the recovered URLs).

---

## 12. What remains UNVERIFIED

- The exact build-flag difference that produces the 21-byte gas delta (§5.3, item 6).
- ~~Whether the native 3.4.3.820 port completes and yields byte-identical output natively.~~
  **RESOLVED 2026-12-19: the native arm64 macOS build completes and yields byte-identical
  `aleph-bees.hex` and `aleph-bees.bin`.**
- The Blackfin `hdmjack` toolchain has **not** been built on this Mac — the assessment in §9 is
  based on reading the recipe and the reference image's library inventory, not on a build attempt.
- `bfin_lib` / module code has not been compiled with any replacement Blackfin compiler.
