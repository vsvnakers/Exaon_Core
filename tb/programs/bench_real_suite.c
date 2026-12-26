#include <stdint.h>

// ============================================================================
// Realistic Multi-KB Benchmark Suite (CoreMark-inspired + Crypto + Algorithms)
// Total working set > 10 KB data + multi-KB code: exposes real L1I/L1D misses,
// pointer-chasing stalls, irregular branches, and RAS overflow behavior.
// ============================================================================

// --- 1) 16x16 Integer Matrix Multiply (3 KB working set) ---
static int32_t matA[256];
static int32_t matB[256];
static int32_t matC[256];

__attribute__((noinline))
static int32_t run_matmul16(void) {
  for (int i = 0; i < 256; ++i) {
    matA[i] = ((i * 7) & 31) - 16;
    matB[i] = ((i * 11) & 31) - 16;
  }
  for (int i = 0; i < 16; ++i) {
    for (int j = 0; j < 16; ++j) {
      int32_t acc = 0;
      for (int k = 0; k < 16; ++k) {
        acc += matA[i * 16 + k] * matB[k * 16 + j];
      }
      matC[i * 16 + j] = acc;
    }
  }
  // Mathematical identity check: sum_{i,j} C[i,j] == sum_k (col_sum(A,k) * row_sum(B,k))
  int32_t sum_c = 0;
  for (int i = 0; i < 256; ++i) sum_c += matC[i];
  int32_t ref = 0;
  for (int k = 0; k < 16; ++k) {
    int32_t ca = 0, rb = 0;
    for (int i = 0; i < 16; ++i) ca += matA[i * 16 + k];
    for (int j = 0; j < 16; ++j) rb += matB[k * 16 + j];
    ref += ca * rb;
  }
  return (sum_c == ref) ? 0 : 1;
}

// --- 2) Linked-List Pointer Chasing (128 nodes = 2 KB, irregular hops) ---
struct Node {
  struct Node *next;
  int32_t      key;
  uint32_t     payload;
  uint32_t     pad;
};
static struct Node list_pool[128];

__attribute__((noinline))
static int32_t run_list_chase(void) {
  // Build a pseudo-random permutation cycle through all 128 nodes (stride coprime to 128)
  uint32_t perm[128];
  for (uint32_t i = 0; i < 128; ++i) {
    perm[i] = (i * 45u + 17u) & 127u;
  }
  for (uint32_t i = 0; i < 128; ++i) {
    uint32_t cur = perm[i];
    uint32_t nxt = perm[(i + 1u) & 127u];
    list_pool[cur].next    = &list_pool[nxt];
    list_pool[cur].key     = (int32_t)((cur * 37u) ^ 0x5au);
    list_pool[cur].payload = cur;
  }
  struct Node *p = &list_pool[perm[0]];
  uint32_t sum_idx = 0;
  int32_t  gt_cnt  = 0;
  for (int step = 0; step < 512; ++step) {
    sum_idx += p->payload;
    if (p->key > 64) ++gt_cnt;
    p = p->next;
  }
  // 4 full cycles of 0..127 -> sum = 4 * (127 * 128 / 2) = 32512
  return (sum_idx == 32512u && gt_cnt > 0) ? 0 : 2;
}

// --- 3) FIPS 180-4 SHA-256 (verified against NIST test vector "abc") ---
static const uint32_t sha256_k[64] = {
  0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
  0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
  0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
  0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
  0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
  0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
  0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
  0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
  return (x >> n) | (x << (32u - n));
}

__attribute__((noinline))
static void sha256_block(uint32_t state[8], const uint32_t block[16]) {
  uint32_t w[64];
  for (int i = 0; i < 16; ++i) w[i] = block[i];
  for (int i = 16; i < 64; ++i) {
    uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
    uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
  uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
  for (int i = 0; i < 64; ++i) {
    uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
    uint32_t ch = (e & f) ^ ((~e) & g);
    uint32_t temp1 = h + S1 + ch + sha256_k[i] + w[i];
    uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
    uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
    uint32_t temp2 = S0 + maj;
    h = g; g = f; f = e; e = d + temp1;
    d = c; c = b; b = a; a = temp1 + temp2;
  }
  state[0] += a; state[1] += b; state[2] += c; state[3] += d;
  state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

__attribute__((noinline))
static int32_t run_sha256_abc(void) {
  uint32_t st[8] = {
    0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
    0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u
  };
  uint32_t blk[16];
  for (int i = 0; i < 16; ++i) blk[i] = 0;
  blk[0]  = 0x61626380u; // "abc" + 0x80 padding
  blk[15] = 24u;         // 24 bits length
  sha256_block(st, blk);
  // Official NIST SHA-256("abc"):
  // ba7816bf 8f01cfea 414140de 5dae2223 b00361a3 96177a9c b410ff61 f20015ad
  if (st[0] != 0xba7816bfu || st[1] != 0x8f01cfeau ||
      st[6] != 0xb410ff61u || st[7] != 0xf20015adu)
    return 3;
  return 0;
}

// --- 4) Sieve of Eratosthenes up to 4096 (4 KB byte array, strided byte stores) ---
static uint8_t sieve_flags[4096];

__attribute__((noinline))
static int32_t run_sieve(void) {
  for (int i = 0; i < 4096; ++i) sieve_flags[i] = 1;
  sieve_flags[0] = 0;
  sieve_flags[1] = 0;
  for (int p = 2; p * p < 4096; ++p) {
    if (sieve_flags[p]) {
      for (int m = p * p; m < 4096; m += p)
        sieve_flags[m] = 0;
    }
  }
  int count = 0;
  for (int i = 2; i < 4096; ++i) count += sieve_flags[i];
  // Exact number of primes < 4096 is 564
  return (count == 564) ? 0 : 4;
}

// --- 5) Recursive Quicksort on 256 Pseudo-Random Ints (stresses RAS overflow + irregular branches) ---
static int32_t qbuf[256];

static void quicksort(int32_t *a, int lo, int hi) {
  if (lo >= hi) return;
  int32_t pivot = a[(lo + hi) >> 1];
  int i = lo, j = hi;
  while (i <= j) {
    while (a[i] < pivot) ++i;
    while (a[j] > pivot) --j;
    if (i <= j) {
      int32_t tmp = a[i]; a[i] = a[j]; a[j] = tmp;
      ++i; --j;
    }
  }
  if (lo < j) quicksort(a, lo, j);
  if (i < hi) quicksort(a, i, hi);
}

__attribute__((noinline))
static int32_t run_quicksort(void) {
  uint32_t x = 0x2468ace1u;
  int32_t sum_before = 0;
  for (int i = 0; i < 256; ++i) {
    x = x * 1664525u + 1013904223u;
    qbuf[i] = (int32_t)(x >> 16) - 32768;
    sum_before += qbuf[i];
  }
  quicksort(qbuf, 0, 255);
  int32_t sum_after = qbuf[0];
  for (int i = 1; i < 256; ++i) {
    if (qbuf[i - 1] > qbuf[i]) return 5;
    sum_after += qbuf[i];
  }
  return (sum_before == sum_after) ? 0 : 6;
}

int main(void) {
  int32_t rc;
  if ((rc = run_matmul16())   != 0) return rc;
  if ((rc = run_list_chase()) != 0) return rc;
  if ((rc = run_sha256_abc()) != 0) return rc;
  if ((rc = run_sieve())      != 0) return rc;
  if ((rc = run_quicksort())  != 0) return rc;
  return 0;
}
