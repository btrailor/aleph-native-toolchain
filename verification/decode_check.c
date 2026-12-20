/* decode_check.c — validate the decoded ADI _float_to_fr32 semantics
 * against Aleph's own host model (common/fract32_emu.c).
 *
 * Decoded ADI structure (from disassembly of fl2dfr.o):
 *   R2 = EXTRACT(R0, 0x1708)   -> IEEE exponent field of the float
 *   if (exp >= 0x7f)  -> saturate to the +/- full-scale extreme
 *   if (exp == 0)     -> return 0
 *   R2 = exp - 0x77             (119 = 127 - 8)
 *   R2 = MAX(R2, -32)           saturating shift clamp
 *   R3 = EXTRACT(R0, 0x17)      -> 23-bit mantissa
 *   BITSET(R3, 0x17)            -> add implicit leading 1 at bit 23
 *   R0 = ASHIFT(R3, R2.L) (S)   -> saturating left shift
 *   if (R0 < 0) R0 = -R0        -> sign applied at the end
 *
 * => fr32 is 1.31 signed fixed point: full scale 1.0 == INT_MAX.
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <limits.h>

/* --- ADI-decoded semantics, expressed with plain C integer ops --- */
static int32_t adi_decoded(float x) {
    uint32_t bits;
    memcpy(&bits, &x, 4);
    int sign = (int)(bits >> 31);
    int exp  = (int)((bits >> 23) & 0xff);
    uint32_t mant = bits & 0x7fffffu;

    if (exp >= 0x7f) {                 /* |x| >= 1.0 or inf/nan */
        return sign ? INT_MIN : INT_MAX;
    }
    if (exp == 0) return 0;            /* zero / denormal */
    mant |= 0x800000u;                /* implicit leading 1 -> bit 23 */
    int shift = exp - 119;             /* 0x77 */
    if (shift < -32) shift = -32;      /* MAX(shift, -32) */
    int64_t v = (int64_t)mant << (shift >= 0 ? shift : 0);
    if (shift < 0) v = (int64_t)mant >> (-shift);
    if (v > INT_MAX) v = INT_MAX;      /* saturating ASHIFT */
    return sign ? (int32_t)(-v) : (int32_t)v;
}

/* --- Aleph's own host model, verbatim from common/fract32_emu.c --- */
static int32_t aleph_emu(float x) {
    if (x < 0.f) {
        if (x < -1.f) return INT_MIN;
        return (int32_t)(((double)(INT_MAX) + 1) * (double)x);
    } else {
        if (x > 1.f) return INT_MAX;
        return (int32_t)((double)INT_MAX * (double)x);
    }
}

/* --- Aleph's other host model, from utils/bfin_sim/fract2float_conv.c --- */
static int32_t aleph_sim(float x) {
    double ret = ((double)x) * ((double)INT_MAX);
    if (ret > (double)((int32_t)INT_MAX)) return INT_MAX;
    if (ret < (double)((int32_t)INT_MIN)) return INT_MIN;
    return (int32_t)ret;
}

int main(void) {
    long total = 0, d_emu = 0, d_sim = 0, maxdiff_emu = 0, maxdiff_sim = 0;
    long long sum_emu = 0, sum_sim = 0;

    /* deterministic sweep over the whole float space, dense near 0 */
    uint32_t u = 0;
    for (long i = 0; i < 4000000; i++) {
        u = (uint32_t)(i * 2654435761u) ^ (uint32_t)(i << 13);
        float x;
        memcpy(&x, &u, 4);
        if (x != x) continue;            /* skip NaN */
        total++;
        int32_t a = adi_decoded(x);
        int32_t b = aleph_emu(x);
        int32_t c = aleph_sim(x);
        if (a != b) { d_emu++; long d = labs((long)a - (long)b);
            if (d > maxdiff_emu) maxdiff_emu = d; sum_emu += d; }
        if (a != c) { d_sim++; long d = labs((long)a - (long)c);
            if (d > maxdiff_sim) maxdiff_sim = d; sum_sim += d; }
    }
    printf("vectors tested           : %ld\n", total);
    printf("decoded vs aleph_emu diff: %ld (%.4f%%)  max=%ld  mean=%.3f\n",
           d_emu, 100.0 * d_emu / total, maxdiff_emu,
           d_emu ? (double)sum_emu / d_emu : 0.0);
    printf("decoded vs aleph_sim diff: %ld (%.4f%%)  max=%ld  mean=%.3f\n",
           d_sim, 100.0 * d_sim / total, maxdiff_sim,
           d_sim ? (double)sum_sim / d_sim : 0.0);
    return 0;
}
