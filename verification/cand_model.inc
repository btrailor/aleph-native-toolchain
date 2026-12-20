/* cand_model.inc — my reimplementation, transcribed verbatim from
 * aleph-toolchain-spike/float_to_fr32.c, for side-by-side comparison
 * against the instruction-level model of the ADI binary.
 */
#include <limits.h>

static s32 cand_fr32(float _x) {
    uint32_t bits;
    int32_t  sign;
    int32_t  expo;
    uint32_t mant;
    int32_t  shift;
    int64_t  v;

    __builtin_memcpy(&bits, &_x, sizeof(bits));

    sign = (int32_t)(bits >> 31);
    expo = (int32_t)((bits >> 23) & 0xffu);
    mant = bits & 0x7fffffu;

    if (expo >= 0x7f) {
        return sign ? INT_MIN : INT_MAX;
    }
    if (expo == 0) {
        return 0;
    }

    mant |= 0x800000u;

    shift = expo - 119;
    if (shift < -32) {
        shift = -32;
    }

    if (shift >= 0) {
        v = (int64_t)mant << shift;
    } else {
        v = (int64_t)mant >> (-shift);
    }
    if (v > (int64_t)INT_MAX) {
        v = (int64_t)INT_MAX;
    }

    return sign ? (s32)(-v) : (s32)v;
}
