#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { CompactStripCaptureSpans = 32, CompactStripMaxSpans = CompactStripCaptureSpans + 2 };
enum { CompactStripVerticalWidthPercent = 175, PassportRowCount = 6 };

typedef struct {
    size_t start;
    size_t end;
} CompactStripSpan;

typedef struct {
    CompactStripSpan spans[CompactStripMaxSpans];
    size_t count;
    size_t width;
} CompactStrip;

typedef struct {
    CompactStripSpan spans[PassportRowCount];
    size_t count;
    size_t widest;
    size_t scale_width;
} PassportRows;

PassportRows compact_strip_passport_rows(const CompactStrip *buttons, size_t source_height,
                                          double width, double height, double gap);

typedef struct {
    size_t leftEnd;
    size_t rightStart;
} DockStripSplit;

typedef struct {
    size_t positions[CompactStripMaxSpans];
    size_t count;
} CompactStripCuts;

typedef struct {
    CompactStripSpan interaction, leading, trailing, previous;
    double scale, spacing, left_capacity, right_capacity;
    size_t source_height;
} DockStripBalance;

typedef struct {
    CompactStripSpan source;
    double x, top, width, height, artwork_width;
    bool upright;
    bool button_plate;
} VerticalStripTile;

typedef struct {
    VerticalStripTile tiles[CompactStripMaxSpans];
    size_t count;
    double width, height;
} VerticalStrip;

typedef struct {
    CompactStrip strip;
    uint64_t wide_labels;
    uint64_t bare_labels;
    uint64_t button_plates;
    uint8_t plate_shades[CompactStripMaxSpans];
    CompactStripSpan native_scroll;
} VerticalControls;

CompactStrip compact_strip_find(const uint8_t *rgba, size_t width, size_t height, size_t stride);
CompactStrip compact_strip_groups(const uint8_t *rgba, size_t width, size_t height, size_t stride);
CompactStripCuts compact_strip_button_cuts(const uint8_t *rgba, size_t width, size_t height, size_t stride,
                                           const CompactStrip *groups);
CompactStripCuts compact_strip_candidate_cuts(const uint8_t *rgba, size_t width, size_t height, size_t stride,
                                              const CompactStrip *groups, const CompactStripCuts *buttons);
CompactStrip compact_strip_refine(const CompactStrip *strip, const CompactStripCuts *cuts);
CompactStrip compact_strip_trim_vertical_buttons(const CompactStrip *strip, const uint8_t *rgba,
                                                 size_t width, size_t height, size_t stride);
VerticalControls compact_strip_vertical_controls(const CompactStrip *strip, const uint8_t *rgba,
                                                size_t width, size_t height, size_t stride);
void compact_strip_extract_button_artwork(const VerticalControls *controls, uint8_t *rgba,
                                          size_t width, size_t height, size_t stride, bool isolate);
CompactStrip compact_strip_clip(const CompactStrip *strip, size_t start, size_t end);
// The three source ranges are disjoint and are drawn in the order given.
CompactStrip compact_strip_select(const CompactStrip *strip, const CompactStripSpan ranges[3]);
DockStripSplit compact_strip_split_dock(const CompactStrip *groups, const CompactStrip *visible,
                                       size_t width, size_t leftCapacity, size_t rightCapacity);
CompactStripSpan compact_strip_balance_dock(const CompactStrip *visible, const CompactStripCuts *cuts,
                                           const DockStripBalance *layout);
size_t compact_strip_picker_close_end(const CompactStrip *groups, size_t width, size_t height);
double compact_strip_source_x(const CompactStrip *strip, double position);
bool compact_strip_spaced_source_x(const CompactStrip *strip, double scale, double gap,
                                  double position, double *source);
VerticalStrip compact_strip_vertical(const CompactStrip *strip, size_t source_height);
VerticalStrip compact_strip_vertical_scaled(const CompactStrip *strip, size_t source_height,
                                            double button_scale, double width_limit);
VerticalStrip compact_strip_vertical_layout(const VerticalControls *controls, size_t source_height,
                                             double button_scale, double width_limit);
VerticalStrip compact_strip_vertical_plate_layout(const VerticalControls *controls, size_t source_height,
                                                   double button_scale, double width_limit,
                                                   double plate_scale, double plate_width_limit);
bool compact_strip_vertical_source(const VerticalStrip *strip, double x, double y,
                                   double *source_x, double *source_y);
bool compact_strip_vertical_spaced_source(const VerticalStrip *strip, double gap, double x, double y,
                                          double *source_x, double *source_y);
