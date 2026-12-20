// WebP encoder for the shelf's quick actions: on macOS, ImageIO only reads WebP, it can't write it.
// libwebp is linked statically, so the dylib is self-contained.
#include <webp/encode.h>
#include <stdint.h>
#include <stddef.h>

size_t komori_webp_encode(const uint8_t* rgba, int w, int h, int stride, float q, int lossless, uint8_t** out) {
  if (lossless) return WebPEncodeLosslessRGBA(rgba, w, h, stride, out);
  return WebPEncodeRGBA(rgba, w, h, stride, q, out);
}
void komori_webp_free(void* p) { WebPFree(p); }
