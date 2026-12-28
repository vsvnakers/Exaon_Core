#include "Vexn_bitmanip.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <random>

int main() {
  Vexn_bitmanip d;
  std::mt19937 rng(10031);
  int legal = 0, samples = 0;
  // Exhaust opcode, bits 31:20 and funct3. Use independent full-word masks.
  for (unsigned code = 0; code < (1 << 22); ++code) {
    d.opcode = code & 127;
    d.upper = (code >> 7) & 4095;
    d.funct3 = code >> 19;
    const unsigned match = (d.upper << 20) | (d.funct3 << 12) | d.opcode;
    for (int i = 0; i < 4096; i++) {
      uint32_t a = (i < 32) ? (1u << i) : i == 32 ? 0 : rng();
      uint32_t b = (i < 32) ? i : rng();
      uint64_t dbl = (uint64_t(a) << 32) | a;
      d.a = a;
      d.b = b;
      d.eval();
      bool valid = true;
      uint32_t r = 0;
      switch (match & 0xfe00707f) {
      case 0x20002033:
        r = a * 2 + b;
        break;
      case 0x20004033:
        r = a * 4 + b;
        break;
      case 0x20006033:
        r = a * 8 + b;
        break;
      case 0x40007033:
        r = a & ~b;
        break;
      case 0x40006033:
        r = a | ~b;
        break;
      case 0x40004033:
        r = ~(a ^ b);
        break;
      case 0x0a004033:
        r = std::min(int32_t(a), int32_t(b));
        break;
      case 0x0a005033:
        r = std::min(a, b);
        break;
      case 0x0a006033:
        r = std::max(int32_t(a), int32_t(b));
        break;
      case 0x0a007033:
        r = std::max(a, b);
        break;
      case 0x60001033:
        r = dbl >> (32 - b % 32);
        break;
      case 0x60005033:
        r = dbl >> (b % 32);
        break;
      case 0x60005013:
        r = dbl >> (d.upper % 32);
        break;
      default:
        switch (match) {
        case 0x08004033:
          r = uint16_t(a);
          break;
        case 0x60001013:
          r = a ? __builtin_clz(a) : 32;
          break;
        case 0x60101013:
          r = a ? __builtin_ctz(a) : 32;
          break;
        case 0x60201013:
          r = __builtin_popcount(a);
          break;
        case 0x60401013:
          r = int8_t(a);
          break;
        case 0x60501013:
          r = int16_t(a);
          break;
        case 0x69805013:
          r = __builtin_bswap32(a);
          break;
        case 0x28705013:
          for (unsigned m = 255; m; m <<= 8)
            if (a & m)
              r |= m;
          break;
        default:
          valid = false;
        }
      }
      if (d.valid != valid || (valid && d.result != r)) {
        printf("Mismatch %08x %08x %08x %08x %08x\n", match, a, b, r, d.result);
        return 1;
      }
      if (!valid)
        break;
      ++samples;
      if (!i)
        ++legal;
    }
  }
  if (legal != 424)
    return 1;
  printf("PASS %d decode combinations, %d legal, %d results\n", 1 << 22, legal,
         samples);
}
