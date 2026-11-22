#pragma once

#include <stddef.h>
#include <stdint.h>

enum { CompactStripMaxSpans = 32 };

typedef struct {
    size_t start;
    size_t end;
} CompactStripSpan;

typedef struct {
    CompactStripSpan spans[CompactStripMaxSpans];
    size_t count;
    size_t width;
} CompactStrip;

CompactStrip compact_strip_find(const uint8_t *rgba, size_t width, size_t height, size_t stride);
CompactStrip compact_strip_clip(const CompactStrip *strip, size_t start, size_t end);
double compact_strip_source_x(const CompactStrip *strip, double position);
