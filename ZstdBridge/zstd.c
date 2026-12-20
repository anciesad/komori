// zstd decompression for the Figma clipboard (fig-kiwi): Compression.framework can't do zstd. libzstd is static.
#include <zstd.h>
#include <stdlib.h>
#include <stdint.h>

size_t komori_zstd_decompress(const void* src, size_t n, uint8_t** out) {
  ZSTD_DCtx* ctx = ZSTD_createDCtx();
  if (!ctx) return 0;
  size_t cap = 1 << 20, len = 0;
  uint8_t* buf = malloc(cap);
  ZSTD_inBuffer in = { src, n, 0 };
  while (in.pos < in.size) {
    if (len == cap) { cap *= 2; buf = realloc(buf, cap); }
    ZSTD_outBuffer o = { buf + len, cap - len, 0 };
    size_t r = ZSTD_decompressStream(ctx, &o, &in);
    if (ZSTD_isError(r)) { free(buf); ZSTD_freeDCtx(ctx); return 0; }
    len += o.pos;
    if (r == 0 && in.pos >= in.size) break;
    if (o.pos == 0 && len < cap) { cap *= 2; buf = realloc(buf, cap); }
  }
  ZSTD_freeDCtx(ctx);
  *out = buf;
  return len;
}
void komori_zstd_free(void* p) { free(p); }
