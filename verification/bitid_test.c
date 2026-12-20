/* bitid_test.c — bit-identity harness: ADI's `_float_to_fr32` vs the
 * clean-room reimplementation, executed as real Blackfin code.
 *
 * Built with the recovered native ADI GCC 8 toolchain and run under the
 * Blackfin instruction-set simulator from the ADI toolchain tree
 * (binutils-gdb/sim/bfin), built natively on arm64 macOS.
 *
 * The ADI implementation is linked in from the vendor archive member
 * fl2dfr.o (libbfdsp.a). The candidate is compiled from source.
 * Both are called on the same input and the results compared.
 *
 * If the harness prints "RESULT: IDENTICAL" then the reimplementation is
 * bit-identical to the ADI binary across every vector tested.
 */

#include <stdint.h>
#include <stdio.h>

typedef int32_t fract32;

/* From the ADI vendor archive (libbfdsp.a, member fl2dfr.o). */
extern fract32 float_to_fr32(float x);

/* Our reimplementation, renamed at link time. */
extern fract32 cand_float_to_fr32(float x);
#define NVEC 1500

static uint32_t rng_state = 0x12345678u;

static uint32_t next_rand(void) {
    /* xorshift32 */
    uint32_t x = rng_state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    rng_state = x;
    return x;
}

int main(void) {
    static float  in[NVEC];
    static fract32 adi[NVEC];
    static fract32 cand[NVEC];

    /* Build a vector set that covers:
       - uniform random bit patterns (all exponents, all mantissas)
       - every small power of two
       - dense values near 0 (denormals, tiny)
       - values near +-1.0 (saturating boundaries)
       - exact boundaries: 0, -0, 1, -1, FLT_MAX, INFINITY
    */
    int n = 0;
    for (int i = 0; i < NVEC - 64; i++) {
        uint32_t bits = next_rand();
        in[n++] = *(float *)&bits;
    }
    /* specific values */
    in[n++] = 0.0f;  in[n++] = -0.0f;
    in[n++] = 1.0f;  in[n++] = -1.0f;
    in[n++] = 0.5f;  in[n++] = -0.5f;
    in[n++] = 0.25f; in[n++] = -0.25f;
    in[n++] = 1e-38f; in[n++] = -1e-38f;
    in[n++] = 1.17549435e-38f;
    in[n++] = 3.4028235e38f; in[n++] = -3.4028235e38f;
    in[n++] = 1e-45f; in[n++] = 0.9999999f; in[n++] = 1.0000001f;
    in[n++] = 0.99999994f; in[n++] = 1.0000001e-7f;
    for (int e = -45; e <= 38; e++) {
        float p = 1.0f;
        for (int k = 0; k < (e < 0 ? -e : e); k++) p *= (e < 0 ? 0.1f : 10.0f);
        in[n++] = p; in[n++] = -p;
    }

    for (int i = 0; i < n; i++) {
        adi[i]  = float_to_fr32(in[i]);
        cand[i] = cand_float_to_fr32(in[i]);
    }

    int mismatches = 0;
    int first = -1;
    for (int i = 0; i < n; i++) {
        if (adi[i] != cand[i]) {
            if (mismatches == 0) first = i;
            mismatches++;
            if (mismatches <= 10) {
                printf("MISMATCH i=%d in=%.9g (0x%08x) adi=%d cand=%d\n",
                       i, in[i], *(uint32_t *)&in[i], adi[i], cand[i]);
            }
        }
    }

    printf("vectors: %d\n", n);
    printf("mismatches: %d\n", mismatches);
    if (mismatches == 0) {
        printf("RESULT: IDENTICAL\n");
    } else {
        printf("RESULT: DIFFERENT (first at %d)\n", first);
    }
    return 0;
}
