/* exhaustive.c — exhaustive bit-identity proof.
 *
 * Compares the instruction-level model of ADI's `_float_to_fr32` (built from
 * the disassembly of fl2dfr.o plus ADI's own simulator semantics) against the
 * clean-room reimplementation, over the ENTIRE 32-bit input space.
 *
 * Every one of the 2^32 possible float bit patterns is tested. NaN inputs are
 * excluded because their payloads are not part of the numeric contract.
 */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <limits.h>

typedef uint32_t u32;
typedef int32_t  s32;
typedef uint64_t u64;
typedef uint8_t  u8;

static u32 bfin_extract(u32 word, u32 desc) {
    u32 width = desc & 0x1f;
    u32 shift = (desc >> 8) & 0x1f;
    u32 mask  = (width >= 32) ? 0xffffffffu : ((1u << width) - 1);
    return (word >> shift) & mask;
}

static u32 bfin_lshift_sat(u64 val, int cnt) {
    const int size = 32;
    int v_i, real_cnt = cnt > size ? size : cnt;
    u64 sgn = ~((val >> (size - 1)) - 1);
    int mask_cnt = size - 1;
    u64 masked, new_val = val;
    u64 mask = ~0;
    mask <<= mask_cnt; sgn <<= mask_cnt; masked = val & mask;
    if (real_cnt > 16) new_val <<= 16, real_cnt -= 16;
    new_val <<= real_cnt;
    masked = new_val & mask;
    if (((val << cnt) >> size) == 0
        || (((val << cnt) >> size) == ~(~0 << cnt) && ((new_val >> (size - 1)) & 0x1)))
        v_i = 0; else v_i = 1;
    new_val &= 0xFFFFFFFF; masked &= 0xFFFFFFFF; sgn &= 0xFFFFFFFF;
    if (v_i || (sgn != masked) || (!sgn && new_val == 0 && val != 0)) {
        new_val = sgn == 0 ? 0x7fffffff : 0x80000000; v_i = 1;
    }
    (void)v_i;
    return (u32)new_val;
}

static u32 bfin_ashiftrt(u64 val, int cnt) {
    const int size = 32;
    int real_cnt = cnt > size ? size : cnt;
    u64 sgn = ~(((val & 0xFFFFFFFFFFull) >> (size - 1)) - 1);
    int sgncnt = size - real_cnt;
    if (sgncnt > 16) sgn <<= 16, sgncnt -= 16;
    sgn <<= sgncnt;
    if (real_cnt > 16) val >>= 16, real_cnt -= 16;
    val >>= real_cnt; val |= sgn;
    return (u32)val;
}

static u32 bfin_ashift_s(u32 v, s32 shft) {
    if (shft < 0) return bfin_ashiftrt(v, -shft);
    return bfin_lshift_sat(v, shft);
}

static int cc_signed_le(u32 a, u32 b){ s32 x=(s32)a,y=(s32)b; return x<y||x==y; }
static int cc_signed_lt(u32 a, u32 b){ return (s32)a<(s32)b; }
static int cc_signed_eq(u32 a, u32 b){ return a==b; }

static s32 adi_fr32(u32 in_bits) {
    u32 R0 = in_bits, R1, R2, R3;
    int CC;
    R1 = 0x1708;
    R3 = 0x7f;
    R2 = bfin_extract(R0, R1);
    CC = cc_signed_le(R3, R2);
    if (CC) goto sat_path;
    CC = cc_signed_eq(R2, 0);
    if (CC) { R0 = 0; return (s32)R0; }
    R1 = 0x77;
    R2 = R2 - R1;
    R3 = 0x17;
    R1 = (u32)(-(s32)0x20);
    R2 = ((s32)R2 > (s32)R1) ? R2 : R1;
    R3 = bfin_extract(R0, R3);
    R3 |= (1u << 0x17);
    CC = cc_signed_lt(R0, 0);
    R0 = bfin_ashift_s(R3, (s32)(int8_t)(u8)(R2 & 0xff));
    R1 = (u32)(-(s32)R0);
    if (CC) R0 = R1;
    return (s32)R0;
sat_path:
    CC = cc_signed_le(R0, 0);
    R0 = (R3 << 0x1f);
    { u32 val = R0;
      if (val >> 31) val = (u32)(-(s32)val);
      if (val == 0x80000000u) val = 0x7fffffffu;
      R1 = val; }
    if (!CC) R0 = R1;
    return (s32)R0;
}

#include "cand_model.inc"

int main(void) {
    u64 total = 0, mism = 0, nan_count = 0;
    u32 first_bad = 0;
    int have_bad = 0;

    for (u64 i = 0; i <= 0xFFFFFFFFull; i++) {
        u32 bits = (u32)i;
        float f; memcpy(&f, &bits, 4);
        if (f != f) { nan_count++; continue; }   /* NaN payload is not numeric */
        total++;
        s32 a = adi_fr32(bits);
        s32 b = cand_fr32(f);
        if (a != b) {
            if (!have_bad) { first_bad = bits; have_bad = 1; }
            if (mism < 10)
                printf("MISMATCH bits=0x%08x f=%.9g adi=%d cand=%d\n", bits, f, a, b);
            mism++;
        }
    }
    printf("exhaustive over all 2^32 bit patterns\n");
    printf("  tested (non-NaN) : %llu\n", (unsigned long long)total);
    printf("  NaN skipped     : %llu\n", (unsigned long long)nan_count);
    printf("  mismatches      : %llu\n", (unsigned long long)mism);
    if (have_bad) printf("  first bad       : 0x%08x\n", first_bad);
    printf("RESULT: %s\n", mism == 0 ? "BIT-IDENTICAL" : "DIFFERENT");
    return 0;
}
