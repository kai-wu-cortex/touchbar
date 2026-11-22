#include "CompactStrip.h"

#include <assert.h>

enum { Width = 120, Height = 20, Stride = Width * 4 };

static void draw(uint8_t *rgba, size_t start, size_t end, uint8_t luminance, uint8_t alpha) {
    for (size_t y = 0; y < Height; ++y) {
        for (size_t x = start; x < end; ++x) {
            uint8_t *p = rgba + y * Stride + x * 4;
            p[0] = p[1] = p[2] = luminance;
            p[3] = alpha;
        }
    }
}

int main(void) {
    uint8_t rgba[Height * Stride];
    draw(rgba, 0, Width, 0, 255);
    draw(rgba, 5, 12, 255, 0);
    assert(compact_strip_find(rgba, Width, Height, Stride).count == 0);

    draw(rgba, 12, 24, 28, 255);
    draw(rgba, 31, 50, 28, 255); // Keep the narrow gap within the first region.
    draw(rgba, 84, 100, 180, 255);
    CompactStrip strip = compact_strip_find(rgba, Width, Height, Stride);
    assert(strip.count == 2 && strip.width == 66);
    assert(strip.spans[0].start == 9 && strip.spans[0].end == 53);
    assert(strip.spans[1].start == 81 && strip.spans[1].end == 103);
    assert(compact_strip_source_x(&strip, 3.5) == 12.5);
    assert(compact_strip_source_x(&strip, 44) == 81);
    assert(compact_strip_source_x(&strip, 50) == 87);
    assert(compact_strip_source_x(&strip, 66) == 103);

    CompactStrip right = compact_strip_clip(&strip, 65, Width);
    assert(right.count == 1 && right.width == 22);
    assert(compact_strip_source_x(&right, 7) == 88);
    CompactStrip clipped = compact_strip_clip(&strip, 30, 90);
    assert(clipped.count == 2 && clipped.width == 32);
    assert(compact_strip_source_x(&clipped, 0) == 30);
    assert(compact_strip_source_x(&clipped, 23) == 81);
    assert(compact_strip_clip(&strip, 60, 80).width == 0);

    draw(rgba, 0, Width, 12, 255);
    assert(compact_strip_find(rgba, Width, Height, Stride).width == Width);
    return 0;
}
