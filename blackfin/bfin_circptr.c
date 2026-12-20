/* bfin_circptr.c — reimplementation of the ADI GCC builtin
 * `__builtin_bfin_circptr`, for toolchains that do not provide it.
 *
 * WHY
 * ---
 * ADI's GCC 4.3.5 (the reference toolchain) implements `__builtin_bfin_circptr`
 * as an INLINE expansion in the Blackfin backend. ADI's GCC 8.0.0 (the
 * recovered vendor source tree) does NOT implement it, so Aleph's
 * `dsp/echoTap.h` and `dsp/buffer16.c` fail to link with undefined
 * references to `___builtin_bfin_circptr`.
 *
 * The reference expansion, captured with the reference compiler (-O2):
 *
 *     LINK 0x0;
 *     R0 += 0x10;        // element size * index
 *     UNLINK;
 *     RTS;
 *
 * and at -O0 (the raw builtin expansion):
 *
 *     M0 = 16 (X);      // element size
 *     R0 = 0 (X);
 *     I0 = R1;          // base pointer
 *     B0 = R2;          // index
 *     L0 = R0;
 *     I0 += M0;         // I0 = base + size
 *     L0 = 0;
 *     R0 = I0;
 *
 * i.e. it computes the address of element `index` in an array whose element
 * size is `size` bytes.
 *
 * This file provides that as an ordinary function so the ADI GCC 8 toolchain
 * can link Aleph's DSP sources that use it. The Blackfin assembler prefixes C
 * identifiers with an underscore, so this object exports
 * `___builtin_bfin_circptr` — exactly the symbol the ADI backend's inline
 * expansion would have produced.
 */

#include <stdint.h>
#include <stddef.h>

void *__builtin_bfin_circptr(void *base, unsigned int size, unsigned int index, unsigned int flags);

void *__builtin_bfin_circptr(void *base, unsigned int size, unsigned int index, unsigned int flags) {
    (void)flags;
    return (void *)((unsigned char *)base + (size_t)size * (size_t)index);
}
