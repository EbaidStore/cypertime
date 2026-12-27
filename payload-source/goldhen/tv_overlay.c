#include "tv_overlay.h"
#include <stdlib.h>
#include <string.h>

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24; }

int ct_image_decode(const uint8_t *d, size_t n, CtImage *out) {
    memset(out, 0, sizeof *out);
    if (n < 12 || memcmp(d, "CTO1", 4)) return 0;
    uint16_t w = rd16(d + 4), h = rd16(d + 6), dw = rd16(d + 8);
    if (!w || !h || w > 2048 || h > 2048 || !dw) return 0;
    size_t total = (size_t)w * h, at = 0;
    uint32_t *px = malloc(total * 4);
    if (!px) return 0;
    for (size_t i = 12; i + 6 <= n && at < total; i += 6) {
        uint16_t count = rd16(d + i);
        uint32_t v = rd32(d + i + 2);
        if (!count || count > total - at) { free(px); return 0; }
        for (uint16_t k = 0; k < count; k++) px[at++] = v;
    }
    if (at != total) { free(px); return 0; }
    out->w = w; out->h = h; out->design_w = dw; out->px = px;
    return 1;
}

void ct_image_free(CtImage *img) { free(img->px); memset(img, 0, sizeof *img); }

/* ---- GCN display tiling (32bpp, 2D thin, 8x8 micro tiles) ----
   Base PS4: 8 pipes (P8_32x32_16x16), 16 banks, macro tile 128x64, bank height 1.
   PS4 Pro: 16 pipes, 8 banks, macro tile 128x128, bank height 2. */
uint32_t ct_tile_element(uint32_t x, uint32_t y) {
    return ((x >> 0) & 1) << 0 | ((x >> 1) & 1) << 1 | ((y >> 0) & 1) << 2 |
           ((x >> 2) & 1) << 3 | ((y >> 1) & 1) << 4 | ((y >> 2) & 1) << 5;
}
static uint32_t pipe_of(uint32_t x, uint32_t y, int neo) {
    uint32_t p = 0;
    p |= (((x >> 3) ^ (y >> 3) ^ (x >> 4)) & 1) << 0;
    p |= (((x >> 4) ^ (y >> 4)) & 1) << 1;
    p |= (((x >> 5) ^ (y >> 5)) & 1) << 2;
    if (neo) p |= (((x >> 6) ^ (y >> 5)) & 1) << 3;
    return p;
}
static uint32_t bank_of(uint32_t x, uint32_t y, uint32_t bank_height, uint32_t banks, uint32_t pipes) {
    uint32_t xs = x >> (pipes == 16 ? 4 : 3);   /* log2(bank_width(1) * pipes) */
    uint32_t ys = y >> (bank_height == 2 ? 1 : 0);
    uint32_t b = 0;
    if (banks == 8) {
        b |= (((xs >> 3) ^ (ys >> 5)) & 1) << 0;
        b |= (((xs >> 4) ^ (ys >> 4) ^ (ys >> 5)) & 1) << 1;
        b |= (((xs >> 5) ^ (ys >> 3)) & 1) << 2;
    } else {
        b |= (((xs >> 3) ^ (ys >> 6)) & 1) << 0;
        b |= (((xs >> 4) ^ (ys >> 5) ^ (ys >> 6)) & 1) << 1;
        b |= (((xs >> 5) ^ (ys >> 4)) & 1) << 2;
        b |= (((xs >> 6) ^ (ys >> 3)) & 1) << 3;
    }
    return b;
}
uint64_t ct_tiled_offset(uint32_t x, uint32_t y, uint32_t pitch, int neo) {
    const uint32_t pipes = neo ? 16 : 8, banks = neo ? 8 : 16, bank_height = neo ? 2 : 1;
    const uint32_t macro_h = neo ? 128 : 64, pipe_bits = neo ? 4 : 3, bank_bits = neo ? 3 : 4;
    const uint64_t tile_bytes = 8 * 8 * 4;                                        /* 256 */
    const uint64_t macro_bytes = (128 / 8) * (macro_h / 8) * tile_bytes / (pipes * banks);
    uint64_t macro_index = (uint64_t)(y / macro_h) * (pitch / 128) + x / 128;
    uint64_t tile_offset = ((y / 8) % bank_height) * tile_bytes;
    uint64_t total = macro_index * macro_bytes + tile_offset + ct_tile_element(x, y) * 4;
    uint64_t pipe = pipe_of(x, y, neo), bank = bank_of(x, y, bank_height, banks, pipes) & (banks - 1);
    return (total & 0xff) | pipe << 8 | bank << (8 + pipe_bits) | (total >> 8) << (8 + pipe_bits + bank_bits);
}

static uint32_t convert(uint32_t bgra, uint32_t format) {
    uint32_t b = bgra & 0xff, g = (bgra >> 8) & 0xff, r = (bgra >> 16) & 0xff;
    switch (format) {
    case CT_FMT_A8B8G8R8_SRGB: return 0xff000000u | b << 16 | g << 8 | r;
    case CT_FMT_A2R10G10B10: case CT_FMT_A2R10G10B10_SRGB: case CT_FMT_A2R10G10B10_PQ: {
        uint32_t r10 = r << 2 | r >> 6, g10 = g << 2 | g >> 6, b10 = b << 2 | b >> 6;
        return 3u << 30 | r10 << 20 | g10 << 10 | b10;
    }
    default: return 0xff000000u | r << 16 | g << 8 | b;
    }
}

void ct_blit(const CtSurface *s, const CtImage *img) {
    if (!s->base || !img->px || !s->width || !s->height || s->pitch < s->width) return;
    uint32_t dw = (uint32_t)((uint64_t)img->w * s->width / img->design_w);
    uint32_t dh = (uint32_t)((uint64_t)img->h * s->width / img->design_w);
    if (!dw || !dh) return;
    if (dw > s->width) dw = s->width;
    if (dh > s->height) dh = s->height;
    uint32_t x0 = (s->width - dw) / 2, y0 = (s->height - dh) / 2;
    volatile uint32_t *fb = (volatile uint32_t *)s->base;
    /* Hard upper bound on any pixel we write. A tiled display buffer is always allocated at least as
       large as its linear equivalent (pitch*height), and tiling only adds padding, so pitch*height is a
       safe ceiling: a write at or beyond it would be outside the game's buffer and would crash the game
       (CE-34878-0). We skip any such write. This makes drawing crash-proof even if the tiling math is
       imperfect for a given game — the worst case is a clipped panel, never a crash. */
    uint64_t max_px = (uint64_t)s->pitch * s->height;
    if (!s->tiled) {
        for (uint32_t y = 0; y < dh; y++) {
            const uint32_t *row = img->px + (size_t)(y * img->h / dh) * img->w;
            uint64_t rowbase = (uint64_t)(y0 + y) * s->pitch + x0;
            for (uint32_t x = 0; x < dw; x++) {
                uint32_t v = row[x * img->w / dw];
                if ((v >> 24) && rowbase + x < max_px) fb[rowbase + x] = convert(v, s->format);
            }
        }
        return;
    }
    for (uint32_t ty = y0 & ~7u; ty < y0 + dh; ty += 8)
        for (uint32_t tx = x0 & ~7u; tx < x0 + dw; tx += 8) {
            uint64_t base = ct_tiled_offset(tx, ty, s->pitch, s->neo) / 4;
            for (uint32_t yy = 0; yy < 8; yy++) {
                uint32_t y = ty + yy;
                if (y < y0 || y >= y0 + dh) continue;
                const uint32_t *row = img->px + (size_t)((y - y0) * img->h / dh) * img->w;
                for (uint32_t xx = 0; xx < 8; xx++) {
                    uint32_t x = tx + xx;
                    if (x < x0 || x >= x0 + dw) continue;
                    uint32_t v = row[(x - x0) * img->w / dw];
                    uint64_t off = base + ct_tile_element(xx, yy);
                    if ((v >> 24) && off < max_px) fb[off] = convert(v, s->format);
                }
            }
        }
}
