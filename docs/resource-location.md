# Resource Location Summary: Native arm64 macOS AVR32 and Blackfin Toolchains

**Date:** 2026-12-18
**Project:** aleph-toolchain
**Purpose:** Capture every source, script, and binary URL found for building native arm64 macOS AVR32 and Blackfin cross toolchains, with verification status and notes.

---

## 1. AVR32 (Atmel AVR32 AP7/UC3)

### 1.1 Native macOS build recipe — `jsnyder/avr32-toolchain`

| Item | Value |
|------|-------|
| Repository | `https://github.com/jsnyder/avr32-toolchain` |
| Purpose | Makefile + patches/scripts to build an AVR32 toolchain on macOS and Linux |
| Last update | 2018-05-08 |
| Build command | `make install-cross` |
| macOS deps (per README) | `brew install mpfr gmp libmpc texinfo libusb-compat` |

The repo’s `Makefile` pins these source versions:

| Component | Version | URL | Status |
|-----------|---------|-----|--------|
| GCC | 4.4.7 | `http://mirror.anl.gov/pub/gnu/gcc/gcc-4.4.7/gcc-4.4.7.tar.bz2` | Known URL; not re-probed this session |
| Binutils | 2.23.1 | `http://mirror.anl.gov/pub/gnu/binutils/binutils-2.23.1.tar.bz2` | Known URL; not re-probed this session |
| Newlib | 1.16.0 | `ftp://sources.redhat.com/pub/newlib/newlib-1.16.0.tar.gz` | Known URL; not re-probed this session |
| Atmel AVR32 patches | 3.4.2 | `http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.2/avr32/avr32-patches.tar.gz` | **DEAD** — domain expired |
| Atmel headers | 6.1.3.1475 | `http://www.atmel.com/Images/atmel-headers-6.1.3.1475.zip` | **DEAD / 403** |

Makefile MD5 sums (recorded for reference):
- GCC 4.4.7: `295709feb4441b04e87dea3f1bab4281`
- Binutils 2.23.1: `33adb18c3048d057ac58d07a3f1adb38`
- Newlib 1.16.0: `bf8f1f9e3ca83d732c00a79a6ef29bc4`
- AVR32 patches 3.4.2: `99b2f4497d264c9200538bb1229fdef9`
- Atmel headers 6.1.3.1475: `d69e8e188470e4fea68a4650442b5750`

### 1.2 The Atmel AVR32 patch set — **RECOVERED 2026-12-19**

> **Status changed 2026-12-19: the patch set was found.** The original URL is dead, but two
> independent GitHub sources carry a file whose MD5 is exactly
> `99b2f4497d264c9200538bb1229fdef9` — the checksum recorded below. See
> `avr32-native-spike-20261219.md` §3 for the full evidence.

| Source | URL | Size | MD5 | Status |
|---|---|---|---|---|
| `denravonska/avr32-toolchain` (fork of jsnyder) | `https://github.com/denravonska/avr32-toolchain/raw/master/downloads/avr32-patches.tar.gz` | 388,996 | `99b2f4497d264c9200538bb1229fdef9` ✅ | **PRIMARY — committed in the repo** |
| `cozycactus/avr32-toolchain-macos-arm64` | `https://github.com/cozycactus/avr32-toolchain-macos-arm64/releases/download/v2026.06.03/avr32-patches.tar.gz` | 388,996 | `99b2f4497d264c9200538bb1229fdef9` ✅ | **SECOND — independent release asset** |
| `embecosm/avr32-toolchain` (re-pack, different layout) | `https://codeload.github.com/embecosm/avr32-toolchain/tar.gz/7ef4d7fae6b44c174ca5583a532076d0230eb5d4` | — | n/a | Same patch *code*; patch files live at `patches/{binutils,gcc,newlib}/` instead of `avr32-patches/…` |

Archive layout: `avr32-patches/{binutils,gcc,newlib}/` — 59 entries
(24 binutils patches, 28 gcc patches, 3 newlib patches).
Apply with `patch -N -p0 <file>`; **every** patch in the archive is `-p0`
(no `+++ b/` headers; no path-depth mismatch between `---` and `+++`).

### 1.3 Working AVR32 toolchain sources and recipes (2026-12-19)

| Resource | URL | What it is |
|---|---|---|
| `lmorrisonnautel/avr32-gnu-toolchain` | `https://github.com/lmorrisonnautel/avr32-gnu-toolchain` | **Published recreation of the exact Atmel `3.4.3.820` release.** Docker recipe + `scripts/build-toolchain.sh`. Verified to produce byte-identical `aleph-bees.hex`. |
| `cozycactus/avr32-toolchain-macos-arm64` | `https://github.com/cozycactus/avr32-toolchain-macos-arm64` | Prebuilt **native arm64 macOS** AVR32 toolchain (GCC 4.4.7 / binutils 2.23.1), release `v2026.06.03`. SHA-256 `7b81496968cc3229d2a65bc699b1c8f9703ee117af9ff12fa7b602211458ad6e`. |
| `embecosm/avr32-gcc` | `https://github.com/embecosm/avr32-gcc` | Full GCC 4.4.7 tree with the AVR32 backend already merged (`gcc/config/avr32/`, 20 files). Independent fallback for the backend. |
| `embecosm/avr32-toolchain` | `https://github.com/embecosm/avr32-toolchain` | Atmel-derived patch tree (55 patches) + build scripts. |
| `lmorrisonnautel` AVR32 Linux / QEMU patches | `https://github.com/lmorrisonnautel/avr32-gnu-toolchain` (`patches/qemu-avr32/`) | AVR32 backends for GCC 4.9/6.5 and binutils 2.25/2.30. Not needed for the 4.4.7/2.23.1 target. |

### 1.4 What the `jsnyder` repo actually contains

Only **one** patch is present in the repository:

- `patches/gcc/00-libstdc++-shared_ptr-without-rtti-bug-42019.patch`
  - `https://raw.githubusercontent.com/jsnyder/avr32-toolchain/master/patches/gcc/00-libstdc++-shared_ptr-without-rtti-bug-42019.patch`

The full Atmel AVR32 patch set was expected to come from `avr32-patches.tar.gz`. Because that tarball is no longer at the original URL, the patch set is the **largest open question** for a native AVR32 build.

### 1.5 Atmel AVR32 patches — archive.org probe results

All tested Wayback Machine URLs returned 404:

| URL | Result |
|-----|--------|
| `https://web.archive.org/web/2014if_/http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.2/avr32/avr32-patches.tar.gz` | 404 |
| `https://web.archive.org/web/2015if_/http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.2/avr32/avr32-patches.tar.gz` | 404 |
| `https://web.archive.org/web/2016if_/http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.2/avr32/avr32-patches.tar.gz` | 404 |
| `https://web.archive.org/web/2020if_/http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.2/avr32/avr32-patches.tar.gz` | 404 |
| `https://web.archive.org/web/2015if_/http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.1/avr32/avr32-patches.tar.gz` | 404 |
| `https://web.archive.org/web/2015if_/http://distribute.atmel.no/tools/opensource/Atmel-AVR-Toolchain-3.4.3/avr32/avr32-patches.tar.gz` | 404 |

Archive.org did return a 200 for `atmel-headers-6.1.3.1475.zip` (5,355,431 bytes), but the headers currently used by Aleph are the newer 6.2.0.742 set.

### 1.6 Current Aleph toolchain provenance (Docker reference)

| Item | Value |
|------|-------|
| Source repo | `https://github.com/samdoshi/avr32-toolchain-linux` |
| Binary tarball | `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-gnu-toolchain-3.4.3.820-linux.any.x86_64.tar.gz` |
| Version | 3.4.3.820 |
| Headers | `avr32-headers-6.2.0.742.zip` |

Verified this session:

| URL | HTTP | Size | Note |
|-----|------|------|------|
| `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-gnu-toolchain-3.4.3.820-linux.any.x86_64.tar.gz` | 200 | 27,447,585 bytes (~26 MB) | Available |
| `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-headers-6.2.0.742.zip` | 200 | 2,638,222 bytes (~2.6 MB) | Available; matches Aleph headers |
| `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-gnu-toolchain-3.4.3.820-linux.any.x86.tar.gz` | 403 | 400 bytes | Not available or wrong URL |
| `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-gnu-toolchain-3.4.3.820-src.tar.gz` | 403/400 | — | Not available at guessed URL |

### 1.7 AVR32 patch-set recovery options — **RESOLVED**

**Status: solved 2026-12-19.** The patch set is recovered from two independent GitHub sources with
an exact MD5 match (see §1.2). The options below are retained for historical context.

1. ~~**Extract patches from the Microchip binary tarball.**~~ **Closed** — the tarball contains no
   source and no patches (verified by full directory walk, 2026-12-19).
2. ~~**Search for a third-party mirror.**~~ **Closed** — mirror found (`denravonska`,
   `cozycactus`, `embecosm`).
3. ~~**Build without the patch set and fix failures incrementally.**~~ **Not viable** — upstream
   GCC 4.4.7 and binutils 2.23.1 contain **zero** AVR32 files; the patch set carries the entire
   backend (`gcc/config/avr32/avr32.c` alone is 8114 lines added by one hunk).
4. ~~**Use the patched source tree inside the Microchip binary tarball.**~~ **Closed** — no such tree.

**Next step for AVR32:** download the Microchip `avr32-gnu-toolchain-3.4.3.820-linux.any.x86_64.tar.gz` and inspect its contents for `src/`, `patches/`, or a pre-patched source tree.

---

## 2. Blackfin (Analog Devices BF533)

### 2.1 Modern upstream bare-metal toolchain — `hdmjack/bfin-elf-toolchain`

| Item | Value |
|------|-------|
| Repository | `https://github.com/hdmjack/bfin-elf-toolchain` |
| Purpose | Build a bare-metal `bfin-elf` toolchain from current GNU releases |
| Last update | 2026-10-17 |
| Build command | `./build.sh` or `PREFIX=/opt/bfin ./build.sh` |
| macOS smoke test | `tests/smoke.sh` |

Source versions pinned in `build.sh`:

| Component | Version | URL | Status |
|-----------|---------|-----|--------|
| Binutils | 2.47 | `https://ftp.gnu.org/gnu/binutils/binutils-2.47.tar.xz` | Available |
| GCC | 16.2.0 | `https://ftp.gnu.org/gnu/gcc/gcc-16.2.0/gcc-16.2.0.tar.xz` | Available |

SHA-256 checksums from `checksums.sha256`:
- `binutils-2.47.tar.xz`: `154ab23b60070e8f27013c22977f1129425d67d1e8acd6e13010e617811e4cff`
- `gcc-16.2.0.tar.xz`: `e6738e29597f733270731aa90600f37ffdc045079dfc27ec7e8192cc81085c3e`

What it builds:
- `bfin-elf-gcc` (C only, no C library)
- `bfin-elf-as`, `ld`, `objcopy`, `objdump`, `nm`, etc.
- `libgcc` (one generic copy; can be rebuilt per CPU with `BFIN_CPU=bf533-any ./build.sh`)

Important caveats:
- **No C library.** Aleph’s Blackfin modules link against the `bfin_lib` runtime, not newlib/uClibc, so this may not be a blocker.
- **Symbol prefix:** Blackfin GCC prefixes C symbols with an underscore (`foo` → `_foo`). The Aleph Makefiles must be checked for any direct symbol references.
- **Long calls:** SDRAM↔L1 code needs `-mlong-calls`.
- **Modern vs. vintage:** This is GCC 16.2.0 / binutils 2.47, not the GCC 4.3.5 / binutils 2.21 used by the current `aleph-builder` image. Output is unlikely to be byte-identical; functional equivalence must be verified by producing a loadable `lines.ldr` and testing on hardware.

### 2.2 Vintage ADI 2014R1-RC2 prebuilt binaries

These match the toolchain currently inside `aleph-builder`:

| URL | HTTP | Size | Note |
|-----|------|------|------|
| `https://downloads.sourceforge.net/project/adi-toolchain/2014R1/2014R1-RC2/i386/blackfin-toolchain-elf-gcc-4.3-2014R1-RC2.i386.tar.bz2` | 200 (redirect) | 59,884,080 bytes (~57 MB) | Available |
| `https://downloads.sourceforge.net/project/adi-toolchain/2014R1/2014R1-RC2/x86_64/blackfin-toolchain-elf-gcc-4.3-2014R1-RC2.x86_64.tar.bz2` | 200 (redirect) | 65,725,375 bytes (~63 MB) | Available |

Verified this session. The tarballs expand to `/opt/uClinux/bfin-elf/bin`.

**Use for native macOS:**
- The i386 tarball is **i386 Linux ELF** — cannot run natively on arm64 macOS and cannot be translated by Rosetta 2.
- The x86_64 tarball is **x86_64 Linux ELF** — also cannot run on macOS.
- Both can be repackaged into an arm64 Linux VM (Colima/Lima/Ubuntu VM) as a stopgap, but that is not a *native* macOS toolchain.
- The 2014R1-RC2 *source* distribution is the missing piece for a true native build. Its exact URL is unverified.

### 2.3 Older community Blackfin repo — `deanm1278/blackfin-plus-gnu`

| Item | Value |
|------|-------|
| Repository | `https://github.com/deanm1278/blackfin-plus-gnu` |
| Purpose | GNU toolchain for Blackfin+ (newer Blackfin variants) |
| Last update | 2018-08-30 |

Likely less relevant to Aleph’s BF533, but listed for completeness. The `hdmjack/bfin-elf-toolchain` repo is the more directly applicable modern option.

---

## 3. Cross-cutting build dependencies

### macOS host prerequisites (from `jsnyder` README)

```bash
brew install mpfr gmp libmpc texinfo libusb-compat
```

For the modern Blackfin build (`hdmjack`), only a working C/C++ compiler, `make`, and `curl` are required; GMP/MPFR/MPC are downloaded by GCC’s `contrib/download_prerequisites`.

### Linux host prerequisites (from `jsnyder` README)

```bash
sudo apt-get install curl flex bison libgmp3-dev libmpfr-dev autoconf build-essential libncurses5-dev libmpc-dev texinfo libusb-dev
```

---

## 4. Gaps and unverified items

| Item | Status | Why it matters |
|------|--------|----------------|
| Atmel AVR32 patches (`avr32-patches.tar.gz`) | **Not located** | Required by `jsnyder/avr32-toolchain` to patch GCC/binutils/newlib for AVR32. Without it, a native AVR32 build is blocked unless the patches can be extracted from the Microchip binary tarball. |
| ADI Blackfin 2014R1-RC2 source | **Not located** | Required for a native toolchain matching the current vintage `aleph-builder` compiler. Without it, the only native option is the modern `hdmjack/bfin-elf-toolchain`. |
| Microchip AVR32 source tarball | **Not located** | A `avr32-gnu-toolchain-3.4.3.820-src.tar.gz` guess returned 403/400. Vendor source packages may exist under a different name/path. |
| Can `jsnyder` build on arm64 macOS? | **Untested** | GCC 4.4.7 + binutils 2.23.1 on Apple Clang 15+ is expected to need patching. |
| Can `hdmjack` produce a loadable `lines.ldr`? | **Untested** | The modern toolchain is promising but must be validated against Aleph’s `modules/lines` build. |
| Byte-identical output | **Unknown** | Not required for functional success, but would prove toolchain equivalence. |

---

## 5. Recommended next actions

1. **Immediate insurance:** Set up Colima on Brett-Mac-Studio per `lima-colima-setup.md` and validate a byte-identical `aleph-bees.hex` build.
2. **AVR32 native spike:** Download `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-gnu-toolchain-3.4.3.820-linux.any.x86_64.tar.gz`, inspect it for a patched source tree or `src/` directory, and document whether the Atmel patch set can be recovered from it.
3. **Blackfin native spike:** Test `hdmjack/bfin-elf-toolchain` by building it on Brett-Mac-Studio and attempting a `modules/lines` build. Determine whether the modern GCC 16.2.0 output produces a valid `lines.ldr`, or whether the vintage ADI toolchain is required.
4. **Source hunt:** If the Microchip tarball does not contain patches, search Buildroot/OpenWrt/Angstrom package archives and old Linux distribution source mirrors for `avr32-patches.tar.gz` or equivalent.

---

## 6. Reference URLs (short list)

- `https://github.com/jsnyder/avr32-toolchain`
- `https://github.com/hdmjack/bfin-elf-toolchain`
- `https://github.com/samdoshi/avr32-toolchain-linux`
- `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-gnu-toolchain-3.4.3.820-linux.any.x86_64.tar.gz`
- `https://ww1.microchip.com/downloads/en/DeviceDoc/avr32-headers-6.2.0.742.zip`
- `https://downloads.sourceforge.net/project/adi-toolchain/2014R1/2014R1-RC2/i386/blackfin-toolchain-elf-gcc-4.3-2014R1-RC2.i386.tar.bz2`
- `https://downloads.sourceforge.net/project/adi-toolchain/2014R1/2014R1-RC2/x86_64/blackfin-toolchain-elf-gcc-4.3-2014R1-RC2.x86_64.tar.bz2`
