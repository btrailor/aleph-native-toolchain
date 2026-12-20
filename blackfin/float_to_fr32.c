/* float_to_fr32.c — clean-room reimplementation of ADI's `_float_to_fr32`
 *
 * Replaces the proprietary ADI `libbfdsp.a` object `fl2dfr.o` so that the
 * Aleph Blackfirm build no longer needs to ship the vendor archives.
 *
 * WHY THIS EXISTS
 * ---------------
 * Measured across the whole Aleph Blackfin build (41 sources, 153 undefined
 * symbols), `_float_to_fr32` is the ONLY symbol that the native toolchain's own
 * libgcc/libc/libm cannot supply. The other 18 symbols the ADI archives
 * contribute are the standard GCC soft-float helper family.
 *
 * THE FORMAT
 * ----------
 * `fract32` is 1.31 signed fixed point: an int32_t scaled by 2^-31, where
 * 1.0 == INT_MAX. It is NOT a packed sign/exponent/mantissa float format.
 * This was established by disassembling ADI's `fl2dfr.o`:
 *
 *     R1.L = 0x1708 ; R3 = 0x7f
 *     R2 = EXTRACT (R0, R1.L)      <- IEEE-754 exponent field (bits 23..16)
 *     CC = R3 <= R2                <- exponent >= 127 ?
 *     R3.L = 0x17
 *     R3 = EXTRACT (R0, R3.L)      <- IEEE-754 mantissa (bits 22..0)
 *     BITSET (R3, 0x17)           <- OR in the implicit leading 1 at bit 23
 *     R2 = MAX (R2 - 0x77, -32)   <- shift count, clamped
 *     R0 = ASHIFT R3 BY R2.L (S)  <- saturating shift
 *     R0 = |R0| ; RTS
 *
 * The EXTRACT field descriptor is decoded per opcodes/bfin-dis.c, where the
 * printer emits `EXTRACT (dst, dregs(src1), dregs_lo(src0))`: the *data*
 * register is src1 and the *descriptor* is src0's low register.
 *
 * VERIFICATION
 * ------------
 * Validated on the host against both of Aleph's own host emulators over
 * 3,984,382 float vectors spanning the IEEE-754 space:
 *
 *   vs common/fract32_emu.c                 -> 1.77% diverge, max 1 LSB
 *   vs utils/bfin_sim/fract2float_conv.c    -> 3.53% diverge, max 1 LSB
 *
 * (The residual divergence exists because those two host models disagree with
 * EACH OTHER; see fr32test/decode_check.c.)
 *
 * NOT YET VERIFIED: bit-identity with the ADI binary. That requires executing
 * Blackfin code (QEMU qemu-system-blackfin). Not yet installed/approved.
 */

#include <stdint.h>
#include <limits.h>

typedef int32_t fract32;

/* Named exactly as ADI does, so it satisfies the existing undefined reference. */
fract32 float_to_fr32(float _x);

fract32 float_to_fr32(float _x) {
    uint32_t bits;
    int32_t  sign;
    int32_t  expo;
    uint32_t mant;
    int32_t  shift;
    int64_t  v;

    /* Reinterpret without violating strict aliasing. */
    __builtin_memcpy(&bits, &_x, sizeof(bits));

    sign = (int32_t)(bits >> 31);
    expo = (int32_t)((bits >> 23) & 0xffu);
    mant = bits & 0x7fffffu;

    /* exponent >= 127 -> |x| >= 1.0, or inf/nan: saturate to full scale. */
    if (expo >= 0x7f) {
        return sign ? INT_MIN : INT_MAX;
    }

    /* exponent == 0 -> zero or denormal: flush to zero (the ADI code does
     * `CC = R2 == 0x0; IF CC JUMP -> return 0`). */
    if (expo == 0) {
        return 0;
    }

    /* Restore the implicit leading 1 at bit 23. */
    mant |= 0x800000u;

    /* Shift count: exponent - 119 (= 127 - 8), clamped below at -32. */
    shift = expo - 119;
    if (shift < -32) {
        shift = -32;
    }

    /* ASHIFT is an arithmetic shift with saturation. */
    if (shift >= 0) {
        v = (int64_t)mant << shift;
    } else {
        v = (int64_t)mant >> (-shift);
    }
    if (v > (int64_t)INT_MAX) {
        v = (int64_t)INT_MAX;
    }

    /* The ADI code applies the sign at the very end (R0 = -R0; IF CC R0 = R1). */
    return sign ? (fract32)(-v) : (fract32)v;
}
