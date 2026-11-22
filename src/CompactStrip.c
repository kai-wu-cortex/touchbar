#include "CompactStrip.h"

#include <stdbool.h>

static bool blank_column(const uint8_t *rgba, size_t height, size_t stride) {
    for (size_t y = 0; y < height; ++y) {
        const uint8_t *pixel = rgba + y * stride;
        if (pixel[3] > 8 && (pixel[0] > 8 || pixel[1] > 8 || pixel[2] > 8)) return false;
    }
    return true;
}

static void append(CompactStrip *strip, size_t start, size_t end) {
    if (end <= start) return;
    if (strip->count == CompactStripMaxSpans) {
        // Keep the remaining pixels together when a frame has many gaps.
        CompactStripSpan *tail = &strip->spans[strip->count - 1];
        strip->width += end - tail->end;
        tail->end = end;
        return;
    }
    strip->spans[strip->count++] = (CompactStripSpan){start, end};
    strip->width += end - start;
}

CompactStrip compact_strip_find(const uint8_t *rgba, size_t width, size_t height, size_t stride) {
    CompactStrip strip = {0};
    if (!rgba || !width || !height || width > stride / 4) return strip;
    const size_t inset = height / 10 + 1;
    const size_t min_gap = height / 2 + 1;
    size_t x = 0;
    while (x < width && blank_column(rgba + x * 4, height, stride)) ++x;
    if (x == width) return strip;
    size_t start = x > inset ? x - inset : 0;
    while (x < width) {
        if (!blank_column(rgba + x * 4, height, stride)) {
            ++x;
            continue;
        }
        const size_t gap = x++;
        while (x < width && blank_column(rgba + x * 4, height, stride)) ++x;
        if (x == width) {
            const size_t end = width - gap > inset ? gap + inset : width;
            append(&strip, start, end);
            return strip;
        }
        if (x - gap >= min_gap && x - gap > 2 * inset) {
            append(&strip, start, gap + inset);
            start = x - inset;
        }
    }
    append(&strip, start, width);
    return strip;
}

CompactStrip compact_strip_clip(const CompactStrip *strip, size_t start, size_t end) {
    CompactStrip result = {0};
    for (size_t i = 0; i < strip->count; ++i) {
        CompactStripSpan span = strip->spans[i];
        append(&result, span.start > start ? span.start : start, span.end < end ? span.end : end);
    }
    return result;
}

double compact_strip_source_x(const CompactStrip *strip, double position) {
    if (!strip->count) return 0;
    if (position <= 0) return strip->spans[0].start;
    if (position >= strip->width) return strip->spans[strip->count - 1].end;
    for (size_t i = 0; i < strip->count; ++i) {
        CompactStripSpan span = strip->spans[i];
        const size_t width = span.end - span.start;
        if (position < width) return span.start + position;
        position -= width;
    }
    return strip->spans[strip->count - 1].end;
}
