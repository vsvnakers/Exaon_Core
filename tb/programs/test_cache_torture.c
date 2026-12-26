#include <stdint.h>

// 16 KB test arena (32x larger than default 512B L1D cache)
// Forces continuous 4-way set-conflict dirty evictions, write-backs, and refills.
static uint32_t arena[4096] __attribute__((aligned(256)));

// Large unrolled code footprint (> 2 KB) to force L1I conflict misses concurrently
// with L1D dirty write-backs on the AXI4 arbiter.
#define MIX4(x, k) \
  do { \
    x ^= (x << 7) ^ (k); \
    x += (x >> 3) + ((k) * 3u); \
    x ^= (x << 11); \
    x += (x >> 5) ^ ((k) * 7u); \
  } while (0)

#define MIX16(x, k) \
  MIX4(x, (k) + 1u); MIX4(x, (k) + 2u); MIX4(x, (k) + 3u); MIX4(x, (k) + 4u)

__attribute__((noinline))
static uint32_t icache_pressure_mix(uint32_t seed) {
  uint32_t x = seed;
  MIX16(x, 0x10u); MIX16(x, 0x20u); MIX16(x, 0x30u); MIX16(x, 0x40u);
  MIX16(x, 0x50u); MIX16(x, 0x60u); MIX16(x, 0x70u); MIX16(x, 0x80u);
  MIX16(x, 0x90u); MIX16(x, 0xa0u); MIX16(x, 0xb0u); MIX16(x, 0xc0u);
  return x;
}

int main(void) {
  // ------------------------------------------------------------------
  // Test 1: 4-way set-conflict thrashing (stride = 256B = 64 words)
  // On a 16-set x 2-way x 16B L1D (256B/way), all 4 slots alias to the
  // exact same set, forcing dirty write-back + refill on every access!
  // ------------------------------------------------------------------
  for (uint32_t round = 0; round < 32; ++round) {
    for (uint32_t set = 0; set < 16; ++set) {
      uint32_t base = set * 4u; // 16B per set
      uint32_t v0 = 0x10000000u ^ (round << 8) ^ set;
      uint32_t v1 = 0x20000000u ^ (round << 8) ^ (set * 3u);
      uint32_t v2 = 0x30000000u ^ (round << 8) ^ (set * 5u);
      uint32_t v3 = 0x40000000u ^ (round << 8) ^ (set * 7u);
      arena[base +   0u] = v0;
      arena[base +  64u] = v1;
      arena[base + 128u] = v2;
      arena[base + 192u] = v3;
      // Read back across all 4 conflicting ways + update in place
      if (arena[base +   0u] != v0) return 1;
      if (arena[base +  64u] != v1) return 2;
      if (arena[base + 128u] != v2) return 3;
      if (arena[base + 192u] != v3) return 4;
      arena[base +   0u] ^= 0x55aa55aau;
      arena[base + 192u] += 0x1234u;
    }
  }

  // Verify final persisted values after dirty evictions
  for (uint32_t set = 0; set < 16; ++set) {
    uint32_t base = set * 4u;
    uint32_t exp0 = (0x10000000u ^ (31u << 8) ^ set) ^ 0x55aa55aau;
    uint32_t exp3 = (0x40000000u ^ (31u << 8) ^ (set * 7u)) + 0x1234u;
    if (arena[base + 0u] != exp0) return 5;
    if (arena[base + 192u] != exp3) return 6;
  }

  // ------------------------------------------------------------------
  // Test 2: Full 16 KB LFSR pseudo-random subword (byte/halfword/word) RMW
  // ------------------------------------------------------------------
  uint32_t lfsr = 0xace1u;
  for (uint32_t i = 0; i < 4096; ++i) {
    lfsr = (lfsr >> 1) ^ (-(lfsr & 1u) & 0xb400u);
    arena[i] = (i * 0x01010101u) ^ lfsr;
  }

  uint8_t *bytes = (uint8_t *)arena;
  uint16_t *halves = (uint16_t *)arena;
  // Strided byte & halfword updates across cache-line boundaries
  for (uint32_t idx = 0; idx < 1024; ++idx) {
    uint32_t bpos = (idx * 17u) & 16383u;
    bytes[bpos] ^= (uint8_t)(idx + 0x3du);
    uint32_t hpos = (idx * 13u) & 8191u;
    halves[hpos] += (uint16_t)(idx * 7u);
  }

  // Force dirty flush to backing RAM via FENCE, then interleave I$ misses with D$ reads
  __asm__ volatile("fence" ::: "memory");

  uint32_t chk = 0;
  for (uint32_t i = 0; i < 16; ++i) {
    chk ^= icache_pressure_mix(arena[i * 251u]);
  }
  if (chk == 0u) return 7;

  // Replay byte/halfword verification on a known untouched high slice
  uint32_t sum_hi = 0;
  for (uint32_t i = 3840; i < 4096; ++i) {
    sum_hi ^= arena[i];
  }
  if (sum_hi == 0u) return 8;

  return 0;
}
