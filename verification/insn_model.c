/* insn_model.c — instruction-level faithful model of ADI's `_float_to_fr32`
 * (the `fl2dfr.o` member of libbfdsp.a).
 *
 * Built from two primary sources, both inside the recovered ADI toolchain tree:
 *
 *   1. the disassembly of fl2dfr.o (the actual vendor binary), and
 *   2. the semantics of each Blackfin instruction as implemented in ADI's own
 *      instruction-set simulator (binutils-gdb/sim/bfin/bfin-sim.c).
 *
 * This models the *instructions*, not any C source, so it is independent of
 * the reimplementation under test.
 *
 * THE ADI CODE (disassembly of fl2dfr.o):
 *
 *   0x00: R1.L = 0x1708;                 descriptor: width 8, shift 23
 *   0x04: R3 = 0x7f (X);
 *   0x08: R2 = EXTRACT (R0, R1.L) (Z);   float exponent
 *   0x0c: CC = R3 <= R2;                 exp >= 127 ?
 *   0x0e: IF CC JUMP 0x36;
 *   0x10: CC = R2 == 0x0;
 *   0x12: IF CC JUMP 0x44;
 *   0x14: R1 = 0x77 (X);
 *   0x18: R2 = R2 - R1;
 *   0x1a: R3.L = 0x17;                   descriptor: width 23, shift 0
 *   0x1e: R1 = -0x20 (X);
 *   0x20: R2 = MAX (R2, R1);
 *   0x24: R3 = EXTRACT (R0, R3.L) (Z);   float mantissa
 *   0x28: BITSET (R3, 0x17);             set bit 23
 *   0x2a: CC = R0 < 0x0;
 *   0x2c: R0 = ASHIFT R3 BY R2.L (S);    saturating shift
 *   0x30: R1 = -R0;
 *   0x32: IF CC R0 = R1;
 *   0x34: RTS;
 *   0x36: CC = R0 <= 0x0;                saturation path
 *   0x38: R0 = R3 << 0x1f;
 *   0x3c: R1 = ABS R0;
 *   0x40: IF !CC R0 = R1;
 *   0x42: RTS;
 *   0x44: R0 = 0x0 (X);
 *   0x46: RTS;
 *
 * INSTRUCTION SEMANTICS (from ADI's simulator, bfin-sim.c):
 *
 *   EXTRACT(R, desc) (Z)   bfin-sim.c:5682
 *       width = desc & 0x1f;  shift = (desc >> 8) & 0x1f;
 *       result = (R >> shift) & ((1 << width) - 1)
 *
 *   ASHIFT R BY n (S)      bfin-sim.c:174 (sopcde==2 branch)
 *       shft = sign-extended low 8 bits of the source's low byte
 *       shft < 0  -> ashiftrt(v, -shft, 32)   (arithmetic right shift)
 *       shft >= 0 -> lshift(v, shft, 32, saturate=(sop==1), overflow=1)
 *
 *   lshift, 32-bit, saturating   bfin-sim.c:751  (copied verbatim below)
 *
 *   CC = dreg op dreg       bfin-sim.c:2290 (decode_CCflag_0)
 *       opc 0/1/2 = signed ==, <, <=
 *       opc 3/4   = unsigned <, <=
 *       signed   <= : cc = an || az
 *       unsigned <= : cc = !ac0 || az
 *
 *   R << 0x1f is a plain logical 32-bit left shift (no saturation).
 */

#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <limits.h>

typedef uint32_t u32;
typedef int32_t  s32;
typedef uint64_t u64;
typedef uint8_t  u8;

/* --- EXTRACT (Z), bfin-sim.c:5682 --- */
static u32 bfin_extract(u32 word, u32 desc) {
    u32 width = desc & 0x1f;
    u32 shift = (desc >> 8) & 0x1f;
    u32 mask  = (width >= 32) ? 0xffffffffu : ((1u << width) - 1);
    return (word >> shift) & mask;
}

/* --- lshift, 32-bit saturating: copied verbatim from ADI bfin-sim.c:751 --- */
static u32 bfin_lshift_sat(u64 val, int cnt) {
    const int size = 32;
    int v_i, real_cnt = cnt > size ? size : cnt;
    u64 sgn = ~((val >> (size - 1)) - 1);
    int mask_cnt = size - 1;
    u64 masked, new_val = val;
    u64 mask = ~0;

    mask <<= mask_cnt;
    sgn <<= mask_cnt;
    masked = val & mask;

    if (real_cnt > 16)
        new_val <<= 16, real_cnt -= 16;

    new_val <<= real_cnt;

    masked = new_val & mask;

    if (((val << cnt) >> size) == 0
        || (((val << cnt) >> size) == ~(~0 << cnt)
            && ((new_val >> (size - 1)) & 0x1)))
        v_i = 0;
    else
        v_i = 1;

    new_val &= 0xFFFFFFFF;
    masked &= 0xFFFFFFFF;
    sgn &= 0xFFFFFFFF;
    if (v_i || (sgn != masked) || (!sgn && new_val == 0 && val != 0)) {
        new_val = sgn == 0 ? 0x7fffffff : 0x80000000;
        v_i = 1;
    }
    (void)v_i;
    return (u32)new_val;
}

/* --- ashiftrt, 32-bit: copied verbatim from ADI bfin-sim.c:702 --- */
static u32 bfin_ashiftrt(u64 val, int cnt) {
    const int size = 32;
    int real_cnt = cnt > size ? size : cnt;
    u64 sgn = ~(((val & 0xFFFFFFFFFFull) >> (size - 1)) - 1);
    int sgncnt = size - real_cnt;
    if (sgncnt > 16)
        sgn <<= 16, sgncnt -= 16;
    sgn <<= sgncnt;
    if (real_cnt > 16)
        val >>= 16, real_cnt -= 16;
    val >>= real_cnt;
    val |= sgn;
    return (u32)val;
}

/* --- ASHIFT R BY n (S), 32-bit, bfin-sim.c:186-203 --- */
static u32 bfin_ashift_s(u32 v, s32 shft) {
    if (shft < 0)
        return bfin_ashiftrt(v, -shft);
    return bfin_lshift_sat(v, shft);
}

/* --- signed compare helpers, bfin-sim.c:2290 --- */
static int cc_signed_le(u32 a, u32 b) {   /* opc 2 */
    s32 sa = (s32)a, sb = (s32)b;
    return (sa < sb) || (sa == sb);
}
static int cc_signed_lt(u32 a, u32 b) {   /* opc 1 */
    return (s32)a < (s32)b;
}
static int cc_signed_eq(u32 a, u32 b) {   /* opc 0 */
    return a == b;
}
static int cc_unsigned_le(u32 a, u32 b) { /* opc 4 */
    return (a <= b);
}

/* --- Faithful instruction-level model of _float_to_fr32 --- */
static s32 adi_fr32(u32 in_bits) {
    u32 R0 = in_bits;      /* the float argument, bit pattern */
    u32 R1, R2, R3;
    int CC;

    /* 0x00: R1.L = 0x1708 */
    R1 = 0x1708;
    /* 0x04: R3 = 0x7f */
    R3 = 0x7f;
    /* 0x08: R2 = EXTRACT(R0, R1.L) */
    R2 = bfin_extract(R0, R1);
    /* 0x0c: CC = R3 <= R2  -- the assembler prints this without an (IU)
     * suffix, so it is the SIGNED <= form (opc 2). */
    CC = cc_signed_le(R3, R2);
    /* 0x0e: IF CC JUMP 0x36 */
    if (CC) goto sat_path;

    /* 0x10: CC = R2 == 0 */
    CC = cc_signed_eq(R2, 0);
    /* 0x12: IF CC JUMP 0x44  -> R0 = 0; RTS */
    if (CC) { R0 = 0; return (s32)R0; }

    /* 0x14: R1 = 0x77 */
    R1 = 0x77;
    /* 0x18: R2 = R2 - R1 */
    R2 = R2 - R1;
    /* 0x1a: R3.L = 0x17 */
    R3 = 0x17;
    /* 0x1e: R1 = -0x20 */
    R1 = (u32)(-(s32)0x20);
    /* 0x20: R2 = MAX(R2, R1)  -- signed maximum */
    R2 = ((s32)R2 > (s32)R1) ? R2 : R1;
    /* 0x24: R3 = EXTRACT(R0, R3.L) */
    R3 = bfin_extract(R0, R3);
    /* 0x28: BITSET(R3, 0x17) */
    R3 |= (1u << 0x17);
    /* 0x2a: CC = R0 < 0x0  (signed) */
    CC = cc_signed_lt(R0, 0);
    /* 0x2c: R0 = ASHIFT R3 BY R2.L (S)
     * The shift count is the sign-extended low byte of R2.L. */
    R0 = bfin_ashift_s(R3, (s32)(int8_t)(u8)(R2 & 0xff));
    /* 0x30: R1 = -R0 */
    R1 = (u32)(-(s32)R0);
    /* 0x32: IF CC R0 = R1 */
    if (CC) R0 = R1;
    /* 0x34: RTS */
    return (s32)R0;

sat_path:
    /* 0x36: CC = R0 <= 0x0  (signed) */
    CC = cc_signed_le(R0, 0);
    /* 0x38: R0 = R3 << 0x1f
     * The ADI encoding is 82 c6 fb 80; the saturating variant would be
     * 82 c6 fb 40 (bit 6 set). Confirmed by assembling both, so this is a
     * PLAIN logical 32-bit shift (sop==2, sopcde==2 in the simulator).
     * R3 still holds 0x7f here, so 0x7f << 31 == 0x80000000. */
    R0 = (R3 << 0x1f);
    /* 0x3c: R1 = ABS R0
     * Per the simulator (bfin-sim.c:5027): ABS saturates, so
     * ABS(0x80000000) == 0x7fffffff rather than wrapping to 0x80000000. */
    {
        u32 val = R0;
        if (val >> 31) val = (u32)(-(s32)val);
        if (val == 0x80000000u) val = 0x7fffffffu;
        R1 = val;
    }
    /* 0x40: IF !CC R0 = R1   (!CC means R0 > 0) */
    if (!CC) R0 = R1;
    /* 0x42: RTS */
    return (s32)R0;
}

/* --- My reimplementation, from float_to_fr32.c --- */
#include "cand_model.inc"

int main(void) {
    long total = 0, mismatch = 0;
    u32 s = 0x12345678u;
    long first = -1;

    for (long i = 0; i < 40000000L; i++) {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5;   /* xorshift32 */
        u32 bits = s;
        float f; memcpy(&f, &bits, 4);
        if (f != f) continue;                     /* skip NaN */
        total++;
        s32 a = adi_fr32(bits);
        s32 b = cand_fr32(f);
        if (a != b) {
            if (mismatch == 0) first = i;
            if (mismatch <= 12)
                printf("MISMATCH i=%ld bits=0x%08x f=%.9g adi=%d cand=%d\n",
                       i, bits, f, a, b);
            mismatch++;
        }
    }
    printf("vectors=%ld mismatches=%ld\n", total, mismatch);
    printf("RESULT: %s\n", mismatch == 0 ? "IDENTICAL" : "DIFFERENT");
    (void)first;
    return 0;
}
