#ifndef CT_TV_OVERLAY_H
#define CT_TV_OVERLAY_H
/* Drawing the shop panel (bill / no time) into the game's display buffers.
   Pure C, no SDK calls: the same code is unit tested on Linux (tests/overlay_test.c). */
#include <stdint.h>
#include <stddef.h>

typedef struct { uint16_t w, h, design_w; uint32_t *px; } CtImage;   /* px: BGRA, alpha 0 = skip */

/* CTO1: "CTO1", u16 w, u16 h, u16 design width, u16 reserved, then (u16 count, u32 BGRA) runs. */
int ct_image_decode(const uint8_t *data, size_t n, CtImage *out);
void ct_image_free(CtImage *img);

/* SceVideoOutPixelFormat values seen in games. */
#define CT_FMT_A8R8G8B8_SRGB   0x80000000u
#define CT_FMT_A8B8G8R8_SRGB   0x80002200u
#define CT_FMT_A2R10G10B10     0x88060000u
#define CT_FMT_A2R10G10B10_SRGB 0x88000000u
#define CT_FMT_A2R10G10B10_PQ  0x88740000u

typedef struct {
    uint8_t *base;
    uint32_t width, height, pitch;   /* pitch in pixels */
    uint32_t format;
    int tiled;                       /* SceVideoOutTilingMode 0 = tiled (display thin), 1 = linear */
    int neo;                         /* PS4 Pro address layout */
} CtSurface;

/* Byte offset of pixel (x, y) in a 32bpp display-tiled surface (GCN 2D thin, as the PS4 scans out). */
uint64_t ct_tiled_offset(uint32_t x, uint32_t y, uint32_t pitch, int neo);
/* Element index of (x & 7, y & 7) inside an 8x8 micro tile. */
uint32_t ct_tile_element(uint32_t x, uint32_t y);

/* Centers the image, scaled from its design width (1920) to the surface width, and draws it. */
void ct_blit(const CtSurface *s, const CtImage *img);
#endif
