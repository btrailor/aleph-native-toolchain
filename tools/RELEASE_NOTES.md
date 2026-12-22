Prebuilt native arm64 macOS cross-toolchains for the Aleph synthesizer.

Both are build outputs — there is no upstream URL that produces an arm64 macOS AVR32 toolchain with the exact Atmel patch set, and the Blackfin one needs per-machine porting fixes. The binaries are therefore published here as release assets; the recipe that reproduces them lives in the repository tree.

## Assets

| File | Size | What it is |
|---|---|---|
| `avr32-toolchain-3.4.3.820.tar.gz` | 33 MB | AVR32 cross-toolchain: gcc 4.4.7, binutils 2.23.1, newlib, Atmel's patch set. Native arm64. Produces **byte-identical firmware** to the reference toolchain (`aleph-bees.hex` SHA-256 `008854dc4027bf863cdc15ff131e42009ed0d09679e693253b224b9e1d419acd`). |
| `blackfin-toolchain-adi-gcc8.tar.gz` | 42 MB | Blackfin cross-toolchain: ADI GCC 8.0.0, binutils 2.29.51, Blackfin newlib, libgcc, libgloss, and the open-source `ldr` writer. Native arm64, built from source. Links Aleph's modules with **zero ADI proprietary binaries**. |
| `blackfin-headers.tar.gz` | 2.8 MB | ADI's `fract*.h` and device headers (LGPL) — the header set the Blackfin sources compile against. |

## Verify

```sh
shasum -a 256 -c SHA256SUMS
```

`SHA256SUMS` is committed in the repository tree.

## Install

### AVR32

```sh
tar -xzf avr32-toolchain-3.4.3.820.tar.gz
export PATH="$PWD/avr32-tools-343820/bin:$PATH"
avr32-gcc --version
```

The device headers ship inside the archive — the upstream source tarball does not include them.

### Blackfin

```sh
tar -xzf blackfin-toolchain-adi-gcc8.tar.gz
tar -xzf blackfin-headers.tar.gz
export PATH="$PWD/bfin-toolchain/bin:$PATH"
bfin-elf-gcc --version
```

Then build Aleph's modules with `blackfin/build-modules.sh` from this repository.
