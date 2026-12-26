#include <stdint.h>

static int32_t mat_a[16];
static int32_t mat_b[16];
static int32_t mat_c[16];
static int32_t sort_buf[32];

static void matmul4(const int32_t *a, const int32_t *b, int32_t *c) {
  for (int i = 0; i < 4; ++i) {
    for (int j = 0; j < 4; ++j) {
      int32_t acc = 0;
      for (int k = 0; k < 4; ++k) {
        acc += a[i * 4 + k] * b[k * 4 + j];
      }
      c[i * 4 + j] = acc;
    }
  }
}

static void insertion_sort(int32_t *arr, int n) {
  for (int i = 1; i < n; ++i) {
    int32_t key = arr[i];
    int j = i - 1;
    while (j >= 0 && arr[j] > key) {
      arr[j + 1] = arr[j];
      --j;
    }
    arr[j + 1] = key;
  }
}

static uint32_t crc32_step(uint32_t crc, uint32_t val) {
  crc ^= val;
  for (int bit = 0; bit < 8; ++bit) {
    if (crc & 1u)
      crc = (crc >> 1) ^ 0xedb88320u;
    else
      crc >>= 1;
  }
  return crc;
}

int main(void) {
  for (int i = 0; i < 16; ++i) {
    mat_a[i] = (i * 3) - 10;
    mat_b[i] = (i * 5) - 20;
  }
  matmul4(mat_a, mat_b, mat_c);

  // Verify diagonal trace & total sum of C = A * B
  int32_t sum_c = 0;
  for (int i = 0; i < 16; ++i)
    sum_c += mat_c[i];

  // Cross-check via row-sum(A) * col-sum(B) identity:
  // sum_{i,j} C[i,j] == sum_k (sum_i A[i,k]) * (sum_j B[k,j])
  int32_t ref_sum = 0;
  for (int k = 0; k < 4; ++k) {
    int32_t col_a = 0, row_b = 0;
    for (int i = 0; i < 4; ++i) col_a += mat_a[i * 4 + k];
    for (int j = 0; j < 4; ++j) row_b += mat_b[k * 4 + j];
    ref_sum += col_a * row_b;
  }
  if (sum_c != ref_sum)
    return 1;

  // Deterministic pseudo-random array + insertion sort check
  uint32_t x = 0x13579bdfu;
  for (int i = 0; i < 32; ++i) {
    x = x * 1664525u + 1013904223u;
    sort_buf[i] = (int32_t)(x >> 16) - 32768;
  }
  insertion_sort(sort_buf, 32);
  for (int i = 1; i < 32; ++i) {
    if (sort_buf[i - 1] > sort_buf[i])
      return 2;
  }

  // CRC32 mixing check with division/modulo
  uint32_t crc = 0xffffffffu;
  for (int i = 0; i < 32; ++i) {
    uint32_t q = (uint32_t)(sort_buf[i] + 40000) / (uint32_t)(i + 3);
    crc = crc32_step(crc, q);
  }
  if (crc == 0u)
    return 3;

  return 0;
}
