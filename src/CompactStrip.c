#include "CompactStrip.h"

#include <stdbool.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

static bool blank_column(const uint8_t *rgba, size_t height, size_t stride) {
    for (size_t y = 0; y < height; ++y) {
        const uint8_t *pixel = rgba + y * stride;
        if (pixel[3] > 8 && (pixel[0] > 8 || pixel[1] > 8 || pixel[2] > 8)) return false;
    }
    return true;
}

static void append_capture(CompactStrip *strip, size_t start, size_t end) {
    if (end <= start) return;
    if (strip->count == CompactStripCaptureSpans) {
        // Keep the remaining pixels together when a frame has many gaps.
        CompactStripSpan *tail = &strip->spans[strip->count - 1];
        strip->width += end - tail->end;
        tail->end = end;
        return;
    }
    strip->spans[strip->count++] = (CompactStripSpan){start, end};
    strip->width += end - start;
}

static CompactStrip find_spans(const uint8_t *rgba, size_t width, size_t height, size_t stride,
                               size_t min_gap, size_t inset) {
    CompactStrip strip = {0};
    if (!rgba || !width || !height || width > stride / 4) return strip;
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
            append_capture(&strip, start, end);
            return strip;
        }
        if (x - gap >= min_gap && x - gap > 2 * inset) {
            append_capture(&strip, start, gap + inset);
            start = x - inset;
        }
    }
    append_capture(&strip, start, width);
    return strip;
}

CompactStrip compact_strip_find(const uint8_t *rgba, size_t width, size_t height, size_t stride) {
    return find_spans(rgba, width, height, stride, height / 2 + 1, height / 10 + 1);
}

CompactStrip compact_strip_groups(const uint8_t *rgba, size_t width, size_t height, size_t stride) {
    // Only treat a gutter as a group boundary. Thin dividers inside a wide
    // control (for example, a row of text suggestions) stay with that control.
    return find_spans(rgba, width, height, stride, height / 12 + 2, 1);
}

static int pixel_luma(const uint8_t *pixel) {
    return (3 * pixel[0] + 6 * pixel[1] + pixel[2]) / 10;
}

static bool button_divider(const uint8_t *rgba, size_t height, size_t stride, size_t x, size_t probe) {
    const size_t top = height / 5, bottom = height - top;
    int shade = pixel_luma(rgba + top * stride + x * 4);
    const size_t allowed_misses = (bottom - top) / 10;
    size_t misses = 0;
    for (size_t y = top; y < bottom; ++y) {
        const uint8_t *pixel = rgba + y * stride + x * 4;
        int left = pixel_luma(pixel - probe * 4), right = pixel_luma(pixel + probe * 4);
        int current = pixel_luma(pixel);
        bool divider = current >= shade - 3 && current <= shade + 3 && left >= current + 7 &&
                       right >= current + 7 && left - right >= -8 && left - right <= 8;
        if (!divider && ++misses > allowed_misses) return false;
    }
    // Native abutting buttons have a narrow, nearly full-height divider.
    return true;
}

static void add_cut(CompactStripCuts *cuts, size_t position) {
    if (cuts->count < CompactStripMaxSpans) cuts->positions[cuts->count++] = position;
}

CompactStripCuts compact_strip_button_cuts(const uint8_t *rgba, size_t width, size_t height, size_t stride,
                                           const CompactStrip *groups) {
    CompactStripCuts cuts = {0};
    if (!rgba || width > stride / 4 || height < 15) return cuts;
    const size_t probe = height / 15 > 3 ? height / 15 : 3;
    for (size_t i = 0; i < groups->count; ++i) {
        CompactStripSpan group = groups->spans[i];
        if (group.end > width || group.end <= group.start) continue;
        if (group.end - group.start > height) {
            size_t previous = group.start;
            for (size_t x = group.start + probe; x + probe < group.end;) {
                if (!button_divider(rgba, height, stride, x, probe)) {
                    ++x;
                    continue;
                }
                const size_t start = x++;
                while (x + probe < group.end && button_divider(rgba, height, stride, x, probe)) ++x;
                const size_t cut = start + (x - start) / 2;
                if (x - start <= 2 * probe && cut - previous >= height / 3 && group.end - cut >= height / 3) {
                    add_cut(&cuts, cut);
                    previous = cut;
                }
            }
        }
        if (i + 1 < groups->count && groups->spans[i + 1].start > group.end)
            add_cut(&cuts, group.end + (groups->spans[i + 1].start - group.end) / 2);
    }
    return cuts;
}

CompactStrip compact_strip_refine(const CompactStrip *strip, const CompactStripCuts *cuts) {
    CompactStrip refined = {.width = strip->width};
    for (size_t i = 0; i < strip->count; ++i) {
        const CompactStripSpan span = strip->spans[i];
        size_t start = span.start;
        for (size_t j = 0; j < cuts->count; ++j) {
            const size_t cut = cuts->positions[j];
            if (cut <= start || cut >= span.end) continue;
            if (refined.count + strip->count - i >= CompactStripMaxSpans) break;
            refined.spans[refined.count++] = (CompactStripSpan){start, cut};
            start = cut;
        }
        refined.spans[refined.count++] = (CompactStripSpan){start, span.end};
    }
    return refined;
}

// A single wide control can use its own scale inside a row. It stays
// intact and does not force every shorter row to shrink with it.
static size_t passport_scale_width(size_t span, size_t items, size_t source_height) {
    const size_t limit = source_height * 6;
    return items == 1 && span > limit ? limit : span;
}

// Wrap only at recognized control boundaries.
PassportRows compact_strip_passport_rows(const CompactStrip *buttons, size_t source_height,
                                          double width, double height, double gap) {
    PassportRows layout = {0};
    if (!source_height || !buttons->count || width <= 0 || height <= 0) return layout;
    struct Partition {
        size_t widest, start;
        double squared_widths;
    } best[PassportRowCount + 1][CompactStripMaxSpans + 1] = {0};
    const size_t count = buttons->count;
    for (size_t end = 1; end <= count; ++end) {
        const size_t span = buttons->spans[end - 1].end - buttons->spans[0].start;
        const size_t fit_width = passport_scale_width(span, end, source_height);
        best[1][end] = (struct Partition){fit_width, 0, (double)span * span};
    }

    double best_scale = 0;
    for (size_t rows = 1; rows <= PassportRowCount && rows <= count; ++rows) {
        if (rows > 1) {
            for (size_t end = rows; end <= count; ++end) {
                struct Partition chosen = {.widest = SIZE_MAX};
                for (size_t start = rows - 1; start < end; ++start) {
                    const size_t span = buttons->spans[end - 1].end - buttons->spans[start].start;
                    const struct Partition prior = best[rows - 1][start];
                    const size_t fit_width = passport_scale_width(span, end - start, source_height);
                    const size_t max_width = prior.widest > fit_width ? prior.widest : fit_width;
                    const double squared = prior.squared_widths + (double)span * span;
                    if (max_width < chosen.widest || (max_width == chosen.widest && squared < chosen.squared_widths))
                        chosen = (struct Partition){max_width, start, squared};
                }
                best[rows][end] = chosen;
            }
        }
        const size_t widest = best[rows][count].widest;
        const double row_room = height - gap * (rows - 1);
        if (!widest || row_room <= 0) continue;
        const double scale = fmin(width / widest, row_room / (rows * source_height));
        if (scale > best_scale) {
            layout.count = rows;
            layout.scale_width = widest;
            best_scale = scale;
        }
    }

    size_t end = count;
    for (size_t row = layout.count; row > 0; --row) {
        const size_t start = best[row][end].start;
        const CompactStripSpan span = {buttons->spans[start].start, buttons->spans[end - 1].end};
        layout.spans[row - 1] = span;
        if (span.end - span.start > layout.widest) layout.widest = span.end - span.start;
        end = start;
    }
    return layout;
}

static bool vertical_button(CompactStripSpan span, size_t source_height) {
    return span.end - span.start <= 4 * source_height;
}

static CompactStripSpan ink_bounds(CompactStripSpan span, const uint8_t *rgba, size_t height, size_t stride) {
    CompactStripSpan ink = span;
    while (ink.start < ink.end && blank_column(rgba + ink.start * 4, height, stride)) ++ink.start;
    if (ink.start == ink.end) return span;
    while (blank_column(rgba + (ink.end - 1) * 4, height, stride)) --ink.end;
    return ink;
}

CompactStrip compact_strip_trim_vertical_buttons(const CompactStrip *strip, const uint8_t *rgba,
                                                 size_t width, size_t height, size_t stride) {
    CompactStrip trimmed = *strip;
    if (!rgba || !height || width > stride / 4) return trimmed;
    for (size_t i = 0; i < trimmed.count; ++i) {
        CompactStripSpan original = trimmed.spans[i];
        if (original.end > width || original.start >= original.end || !vertical_button(original, height)) continue;
        CompactStripSpan button = ink_bounds(original, rgba, height, stride);
        trimmed.spans[i] = button;
        trimmed.width -= (button.start - original.start) + (original.end - button.end);
    }
    return trimmed;
}

_Static_assert(CompactStripMaxSpans <= 64, "Vertical control flags must cover every source span");

static bool neutral_pixel(const uint8_t *pixel) {
    int low = pixel[0], high = pixel[0];
    for (size_t channel = 1; channel < 3; ++channel) {
        if (pixel[channel] < low) low = pixel[channel];
        if (pixel[channel] > high) high = pixel[channel];
    }
    return pixel[3] > 200 && high - low <= 12;
}

static bool neutral_plate(const uint8_t *pixels, size_t stride, size_t height, CompactStripSpan span) {
    size_t length = span.end - span.start;
    size_t row = height / 8;
    for (size_t i = 1; i <= 7; ++i) {
        size_t x = span.start + length * i / 8;
        const uint8_t *upper = pixels + row * stride + x * 4;
        const uint8_t *lower = pixels + (height - 1 - row) * stride + x * 4;
        if (!neutral_pixel(upper) || !neutral_pixel(lower) ||
            pixel_luma(upper) < 26 || pixel_luma(lower) < 26) return false;
    }
    return true;
}

static bool vertical_ink(const uint8_t *pixels, size_t stride, size_t height, size_t x) {
    const int background = pixel_luma(pixels + (height / 8) * stride + x * 4);
    unsigned visible = 0;
    for (size_t y = height / 4; y < height - height / 4; ++y) {
        const uint8_t *pixel = pixels + y * stride + x * 4;
        int delta = pixel_luma(pixel) - background;
        if ((delta >= 28 || delta <= -28) && ++visible >= 2) return true;
    }
    return false;
}

static int plate_shade(const uint8_t *pixels, size_t stride, size_t height, size_t x) {
    size_t row = height / 5;
    return (pixel_luma(pixels + row * stride + x * 4) +
            pixel_luma(pixels + (height - 1 - row) * stride + x * 4)) / 2;
}

// A segmented control has small glyphs repeated at the center of equally
// sized hit regions, even when the selected segment hides a divider.
static CompactStripCuts vertical_segment_cuts(const uint8_t *pixels, size_t stride, size_t height,
                                                CompactStripSpan span) {
    CompactStripCuts cuts = {0};
    size_t starts[8], ends[8], count = 0;
    for (size_t x = span.start + height / 5; x < span.end - height / 5; ++x) {
        if (!vertical_ink(pixels, stride, height, x)) continue;
        if (count == 0 || x - ends[count - 1] > height / 2) {
            if (count == sizeof starts / sizeof starts[0]) return cuts;
            starts[count++] = x;
        }
        ends[count - 1] = x;
    }
    size_t glyphs = 0;
    for (size_t i = 0; i < count; ++i) {
        if (ends[i] - starts[i] < height / 7) continue;
        starts[glyphs] = starts[i];
        ends[glyphs++] = ends[i];
    }
    count = glyphs;
    if (count < 3) return cuts;
    const double step = (double)(span.end - span.start) / count;
    if (step < height || step > 3 * height) return cuts;
    for (size_t i = 0; i < count; ++i) {
        const double center = (starts[i] + ends[i]) * 0.5;
        if (ends[i] - starts[i] > height * 1.4 ||
            fabs(center - (span.start + (i + 0.5) * step)) > step * 0.18) return cuts;
    }
    for (size_t i = 1; i < count; ++i) {
        const size_t midpoint = (size_t)lround((starts[i - 1] + ends[i - 1] + starts[i] + ends[i]) * 0.25);
        size_t cut = midpoint;
        int strength = 20;
        for (size_t x = midpoint - height / 9; x <= midpoint + height / 9; ++x) {
            int edge = abs(plate_shade(pixels, stride, height, x) - plate_shade(pixels, stride, height, x - 1));
            if (edge > strength) {
                strength = edge;
                cut = x;
            }
        }
        add_cut(&cuts, cut);
    }
    return cuts;
}

static bool centered_plate_label(const uint8_t *pixels, size_t stride, size_t height, CompactStripSpan span) {
    size_t first = span.end, last = span.start;
    const size_t length = span.end - span.start;
    if (length > 6 * height) return false;
    for (size_t x = span.start + height / 5; x < span.end - height / 5; ++x) {
        if (!vertical_ink(pixels, stride, height, x)) continue;
        if (first == span.end) first = x;
        last = x;
    }
    if (first == span.end || last - first < height / 2) return false;
    double leading = (double)(first - span.start);
    double trailing = (double)(span.end - 1 - last);
    return leading > height * 0.45 && trailing > height * 0.45 &&
           fabs(leading - trailing) < height * 0.65;
}

static bool bare_neutral_label(const uint8_t *pixels, size_t stride, size_t height, CompactStripSpan span) {
    if (span.end - span.start < height || span.end - span.start > 5 * height) return false;
    unsigned ink_rows = 0;
    int peak = 0;
    for (size_t y = 0; y < height; ++y) {
        bool has_ink = false;
        for (size_t x = span.start; x < span.end; ++x) {
            const uint8_t *pixel = pixels + y * stride + x * 4;
            if (pixel_luma(pixel) <= 14) continue;
            if (!neutral_pixel(pixel)) return false;
            has_ink = true;
            int luma = pixel_luma(pixel);
            if (luma > peak) peak = luma;
        }
        if (has_ink) {
            if (y < height / 7 || y >= height - height / 7) return false;
            ++ink_rows;
        }
    }
    return peak > 35 && ink_rows >= height / 5 && ink_rows <= height * 3 / 5;
}

static bool fading_edge(const uint8_t *pixels, size_t stride, size_t height, CompactStripSpan span, bool trailing) {
    size_t width = span.end - span.start;
    if (width < height / 5) return false;
    size_t inset = height / 3;
    if (inset > width / 2) inset = width / 2;
    size_t edge = trailing ? span.end - 2 : span.start + 1;
    size_t middle = trailing ? edge - inset / 2 : edge + inset / 2;
    size_t interior = trailing ? edge - inset : edge + inset;
    int outside = plate_shade(pixels, stride, height, edge);
    int halfway = plate_shade(pixels, stride, height, middle);
    int inside = plate_shade(pixels, stride, height, interior);
    return outside > 8 && halfway - outside >= 5 && inside - halfway >= 5;
}

static void remove_clipped_scroll_items(VerticalControls *controls, const uint8_t *pixels,
                                       size_t width, size_t stride, size_t height) {
    CompactStrip *strip = &controls->strip;
    uint64_t omitted = 0;
    for (size_t i = 0; i + 2 < strip->count; ++i) {
        if (!(controls->bare_labels & (UINT64_C(1) << i))) continue;
        if (strip->spans[i + 1].end > width) continue;
        CompactStripSpan first = ink_bounds(strip->spans[i + 1], pixels, height, stride);
        if (first.start > strip->spans[i].end + height / 2) continue;
        CompactStripSpan last = first;
        size_t end = i + 1, normal_width = 0;
        for (size_t j = i + 1; j < strip->count; ++j) {
            if (strip->spans[j].end > width) break;
            CompactStripSpan next = ink_bounds(strip->spans[j], pixels, height, stride);
            if (next.start >= last.end + height / 2 || (controls->bare_labels & (UINT64_C(1) << j))) break;
            if (controls->wide_labels & (UINT64_C(1) << j)) {
                size_t full_width = next.end - next.start;
                if (full_width > normal_width) normal_width = full_width;
            }
            last = next;
            end = j;
        }
        if (!normal_width || end <= i + 1) continue;
        const bool leading_fade = fading_edge(pixels, stride, height, first, false);
        const bool trailing_fade = fading_edge(pixels, stride, height, last, true);
        if (leading_fade && first.end - first.start < normal_width * 9 / 10)
            omitted |= UINT64_C(1) << (i + 1);
        if (trailing_fade && last.end - last.start < normal_width * 9 / 10)
            omitted |= UINT64_C(1) << end;
        if (leading_fade || trailing_fade) {
            controls->native_scroll = (CompactStripSpan){first.start, last.end};
            break;
        }
    }
    if (!omitted) return;
    VerticalControls visible = {.native_scroll = controls->native_scroll};
    for (size_t i = 0; i < strip->count; ++i) {
        uint64_t flag = UINT64_C(1) << i;
        if (omitted & flag) continue;
        uint64_t next = UINT64_C(1) << visible.strip.count;
        CompactStripSpan span = strip->spans[i];
        visible.strip.spans[visible.strip.count++] = span;
        visible.strip.width += span.end - span.start;
        if (controls->wide_labels & flag) visible.wide_labels |= next;
        if (controls->bare_labels & flag) visible.bare_labels |= next;
    }
    *controls = visible;
}

// Verify that the same flat, neutral surface spans both sides of the
// glyph. Colored suggestion rows, circular close keys and sliders keep their native pixels.
static uint8_t dark_button_shade(const uint8_t *pixels, size_t stride, size_t height, CompactStripSpan span) {
    const size_t rows[] = {height / 7, height - 1 - height / 7};
    const size_t length = span.end - span.start;
    int samples[14];
    size_t count = 0;
    for (size_t row = 0; row < 2; ++row) {
        for (size_t i = 1; i <= 7; ++i) {
            const uint8_t *pixel = pixels + rows[row] * stride + (span.start + length * i / 8) * 4;
            samples[count++] = neutral_pixel(pixel) ? pixel_luma(pixel) : -1;
        }
    }
    for (size_t i = 0; i < count; ++i) {
        int shade = samples[i];
        if (shade < 24 || shade > 112) continue;
        size_t upper = 0, lower = 0;
        for (size_t j = 0; j < 7; ++j) {
            upper += abs(samples[j] - shade) <= 5;
            lower += abs(samples[j + 7] - shade) <= 5;
        }
        if (upper >= 5 && lower >= 5) return (uint8_t)shade;
    }
    return 0;
}

VerticalControls compact_strip_vertical_controls(const CompactStrip *strip, const uint8_t *pixels,
                                                size_t width, size_t height, size_t stride) {
    VerticalControls controls = {.strip = *strip};
    if (!pixels || height < 15 || width > stride / 4) return controls;
    CompactStripCuts segment_cuts = {0};
    for (size_t i = 0; i < strip->count; ++i) {
        CompactStripSpan span = strip->spans[i];
        if (span.end > width || span.start >= span.end || vertical_button(span, height)) continue;
        span = ink_bounds(span, pixels, height, stride);
        if (!neutral_plate(pixels, stride, height, span)) continue;
        CompactStripCuts cuts = vertical_segment_cuts(pixels, stride, height, span);
        for (size_t j = 0; j < cuts.count; ++j) add_cut(&segment_cuts, cuts.positions[j]);
    }
    controls.strip = compact_strip_refine(strip, &segment_cuts);
    controls.strip = compact_strip_trim_vertical_buttons(&controls.strip, pixels, width, height, stride);
    for (size_t i = 0; i < controls.strip.count; ++i) {
        CompactStripSpan span = controls.strip.spans[i];
        if (span.end > width || span.start >= span.end) continue;
        if (bare_neutral_label(pixels, stride, height, span)) {
            controls.bare_labels |= UINT64_C(1) << i;
        } else if (!vertical_button(span, height)) {
            CompactStripSpan ink = ink_bounds(span, pixels, height, stride);
            if (neutral_plate(pixels, stride, height, ink) && centered_plate_label(pixels, stride, height, ink)) {
                controls.strip.spans[i] = ink;
                controls.strip.width -= (ink.start - span.start) + (span.end - ink.end);
                controls.wide_labels |= UINT64_C(1) << i;
            }
        }
    }
    remove_clipped_scroll_items(&controls, pixels, width, stride, height);
    for (size_t i = 0; i < controls.strip.count; ++i) {
        const CompactStripSpan span = controls.strip.spans[i];
        const uint64_t flag = UINT64_C(1) << i;
        if (span.start >= span.end || span.end > width || (controls.bare_labels & flag) ||
            (!vertical_button(span, height) && !(controls.wide_labels & flag))) continue;
        uint8_t shade = dark_button_shade(pixels, stride, height, span);
        if (shade) {
            controls.button_plates |= flag;
            controls.plate_shades[i] = shade;
        }
    }
    return controls;
}

void compact_strip_extract_button_artwork(const VerticalControls *controls, uint8_t *pixels,
                                          size_t width, size_t height, size_t stride, bool isolate) {
    for (size_t y = 0; y < height; ++y) {
        uint8_t *row = pixels + y * stride;
        size_t previous_end = 0;
        for (size_t i = 0; i < controls->strip.count; ++i) {
            if (!(controls->button_plates & (UINT64_C(1) << i))) continue;
            const CompactStripSpan span = controls->strip.spans[i];
            const int shade = controls->plate_shades[i];
            const size_t side_inset = (span.end - span.start) / 8;
            // The GPU samples across crop edges. Leave transparent pixels
            // between plates so the neighboring source image cannot bleed in.
            if (isolate) memset(row + previous_end * 4, 0, (span.start - previous_end) * 4);
            previous_end = span.end;
            for (size_t x = span.start; x < span.end; ++x) {
                uint8_t *pixel = row + x * 4;
                // Rounding belongs to the plate. Retain dark and colored
                // details only in the interior, away from the corners.
                const bool interior = y >= height / 6 && y < height - height / 6 &&
                    x >= span.start + side_inset && x < span.end - side_inset;
                int alpha = 0;
                for (size_t c = 0; c < 3; ++c) {
                    int delta = pixel[c] - shade;
                    int coverage = delta > 4 ? (delta * 255 + 254 - shade) / (255 - shade) :
                        (delta < -4 && interior ? (-delta * 255 + shade - 1) / shade : 0);
                    if (coverage > alpha) alpha = coverage;
                }
                if (!pixel[3] || !alpha) {
                    memset(pixel, 0, 4);
                    continue;
                }
                const int backdrop = (shade * (255 - alpha) + 127) / 255;
                for (size_t c = 0; c < 3; ++c) {
                    int ink = pixel[c] - backdrop;
                    pixel[c] = (uint8_t)(ink < 0 ? 0 : (ink > alpha ? alpha : ink));
                }
                pixel[3] = (uint8_t)alpha;
            }
        }
        if (isolate) memset(row + previous_end * 4, 0, (width - previous_end) * 4);
    }
}

static bool candidate_ink(const uint8_t *rgba, size_t height, size_t stride, size_t x, int background) {
    unsigned bright = 0;
    for (size_t y = height / 5; y < height - height / 5; ++y) {
        const uint8_t *pixel = rgba + y * stride + x * 4;
        if (pixel[3] > 200 && pixel_luma(pixel) > background + 55 && ++bright >= 2) return true;
    }
    return false;
}

CompactStripCuts compact_strip_candidate_cuts(const uint8_t *rgba, size_t width, size_t height, size_t stride,
                                              const CompactStrip *groups, const CompactStripCuts *buttons) {
    CompactStripCuts cuts = {0};
    if (!rgba || width > stride / 4 || height < 20) return cuts;
    CompactStrip blocks = compact_strip_refine(groups, buttons);
    for (size_t i = 0; i < blocks.count; ++i) {
        const CompactStripSpan span = blocks.spans[i];
        if (span.end > width || span.end - span.start <= 4 * height) continue;
        const uint8_t *background = rgba + (height / 8) * stride + (span.start + height / 2) * 4;
        // The system candidate shelf uses a continuous slate-blue background.
        if (background[3] < 200 || background[1] < background[0] + 7 ||
            background[2] < background[0] + 14) continue;
        int luma = pixel_luma(background);
        CompactStripCuts labels = {0};
        size_t first = 0, last = 0;
        for (size_t x = span.start; x < span.end; ++x) {
            if (!candidate_ink(rgba, height, stride, x, luma)) continue;
            if (last && x - last > height / 3) {
                if (last - first > 3 * height) {
                    labels.count = 0;
                    break;
                }
                add_cut(&labels, last + (x - last) / 2);
                first = x;
            }
            if (!last) first = x;
            last = x;
        }
        if (labels.count < 2 || last - first > 3 * height) continue;
        // Accept only shelves where every resulting candidate fits one key.
        size_t start = span.start;
        bool fits = true;
        for (size_t j = 0; j < labels.count; ++j) {
            size_t end = labels.positions[j];
            fits &= end - start <= 4 * height && end - start >= height / 2;
            start = end;
        }
        if (!fits || span.end - start > 4 * height || span.end - start < height / 2) continue;
        for (size_t j = 0; j < labels.count; ++j) add_cut(&cuts, labels.positions[j]);
    }
    return cuts;
}

CompactStrip compact_strip_clip(const CompactStrip *strip, size_t start, size_t end) {
    const CompactStripSpan ranges[3] = {{start, end}};
    return compact_strip_select(strip, ranges);
}

CompactStrip compact_strip_select(const CompactStrip *strip, const CompactStripSpan ranges[3]) {
    CompactStrip result = {0};
    for (size_t range = 0; range < 3; ++range) {
        if (ranges[range].end <= ranges[range].start) continue;
        for (size_t i = 0; i < strip->count; ++i) {
            const CompactStripSpan span = strip->spans[i];
            const size_t start = span.start > ranges[range].start ? span.start : ranges[range].start;
            const size_t end = span.end < ranges[range].end ? span.end : ranges[range].end;
            if (end <= start) continue;
            if (result.count == CompactStripMaxSpans) return result;
            result.spans[result.count++] = (CompactStripSpan){start, end};
            result.width += end - start;
        }
    }
    return result;
}

DockStripSplit compact_strip_split_dock(const CompactStrip *groups, const CompactStrip *visible,
                                       size_t width, size_t leftCapacity, size_t rightCapacity) {
    DockStripSplit split = {0, width};
    const size_t mid = width / 2;
    for (size_t i = 0; i < groups->count; ++i) {
        size_t end = groups->spans[i].end;
        if (end > mid || compact_strip_clip(visible, 0, end).width > leftCapacity) break;
        split.leftEnd = end;
    }
    for (size_t i = groups->count; i > 0; --i) {
        size_t start = groups->spans[i - 1].start;
        if (start < mid || compact_strip_clip(visible, start, width).width > rightCapacity) break;
        split.rightStart = start;
    }
    // Put the cuts inside gutters. Any visible padding around the groups
    // belongs to its nearest group, never to a new blank middle window.
    for (size_t i = 0; i + 1 < groups->count; ++i) {
        size_t end = groups->spans[i].end;
        size_t start = groups->spans[i + 1].start;
        if (split.leftEnd == end && split.rightStart == start) {
            split.leftEnd = split.rightStart = end + (start - end) / 2;
            break;
        }
    }
    if (groups->count && split.leftEnd == groups->spans[groups->count - 1].end) {
        split.leftEnd = width;
    } else if (groups->count && split.rightStart == groups->spans[0].start) {
        split.rightStart = 0;
    }
    return split;
}

static double dock_content_width(size_t pixels, size_t pieces, const DockStripBalance *layout) {
    return pixels * layout->scale + (pieces ? pieces - 1 : 0) * layout->spacing;
}

CompactStripSpan compact_strip_balance_dock(const CompactStrip *visible, const CompactStripCuts *cuts,
                                           const DockStripBalance *layout) {
    CompactStripSpan best = {0}, previous = {0};
    CompactStrip interaction = compact_strip_clip(visible, layout->interaction.start, layout->interaction.end);
    CompactStrip leading = compact_strip_clip(visible, layout->leading.start, layout->leading.end);
    CompactStrip trailing = compact_strip_clip(visible, layout->trailing.start, layout->trailing.end);
    interaction = compact_strip_refine(&interaction, cuts);
    leading = compact_strip_refine(&leading, cuts);
    trailing = compact_strip_refine(&trailing, cuts);
    size_t shortcut_pixels = leading.width + trailing.width;
    size_t shortcut_pieces = leading.count + trailing.count;
    double left = dock_content_width(interaction.width, interaction.count, layout);
    double right = dock_content_width(shortcut_pixels, shortcut_pieces, layout);
    if (right <= left || shortcut_pieces < 2) return best;

    double best_overflow = fmax(0, right - layout->right_capacity);
    double best_difference = right - left;
    double previous_overflow = 0, previous_difference = 0;
    const CompactStrip *pools[] = {&trailing, &leading};
    for (size_t p = 0; p < 2; ++p) {
        const CompactStrip *pool = pools[p];
        if (!pool->count) continue;
        const CompactStripSpan first = pool->spans[0];
        // Keep the first leading key (usually Esc or Close) and a narrow
        // trailing chevron on their original side.
        size_t start = p == 1 || first.end - first.start <= layout->source_height ? 1 : 0;
        for (size_t i = start; i < pool->count; ++i) {
            size_t pixels = 0;
            for (size_t j = i; j < pool->count; ++j) {
                pixels += pool->spans[j].end - pool->spans[j].start;
                size_t pieces = j - i + 1;
                if (pieces >= shortcut_pieces) break;
                double left_after = dock_content_width(interaction.width + pixels, interaction.count + pieces, layout);
                if (left_after > layout->left_capacity) break;
                double right_after = dock_content_width(shortcut_pixels - pixels, shortcut_pieces - pieces, layout);
                double overflow = fmax(0, right_after - layout->right_capacity);
                double difference = fabs(left_after - right_after);
                if (difference >= right - left) continue;
                CompactStripSpan transfer = {pool->spans[i].start, pool->spans[j].end};
                if (transfer.start == layout->previous.start && transfer.end == layout->previous.end) {
                    previous = transfer;
                    previous_overflow = overflow;
                    previous_difference = difference;
                }
                if (overflow < best_overflow || (overflow == best_overflow && difference < best_difference)) {
                    best = transfer;
                    best_overflow = overflow;
                    best_difference = difference;
                }
            }
        }
    }
    // Reuse a nearly equivalent transfer as the Dock animates so the keys
    // stay put between adjacent size samples.
    if (best.end && previous.end && previous_overflow <= best_overflow + 0.5 &&
        previous_difference <= best_difference + 8) return previous;
    return best;
}

size_t compact_strip_picker_close_end(const CompactStrip *groups, size_t width, size_t height) {
    // The native emoji picker has a round close control and dense trailing
    // slots. Expanding the categories moves the close control right and
    // places the category buttons and search in one wide group next to it.
    if (groups->count < 10 || !height) return 0;
    CompactStripSpan close = groups->spans[0];
    CompactStripSpan next = groups->spans[1];
    if (close.start < height / 3 || close.end - close.start > height ||
        close.end - close.start < height / 2) return 0;
    size_t gap = next.start - close.end;
    if (close.end > 2 * height &&
        (close.end > width / 3 || gap > 2 * height || next.end - next.start < 10 * height)) return 0;
    if (groups->spans[groups->count - 1].end + 2 * height < width) return 0;
    size_t slots = 0, trailing = 0;
    for (size_t i = 1; i < groups->count; ++i) {
        CompactStripSpan span = groups->spans[i];
        size_t size = span.end - span.start;
        if (size < height / 4 || size > 3 * height / 2) continue;
        ++slots;
        if (span.start >= width * 2 / 3) ++trailing;
    }
    if (slots < 8 || trailing < 3) return 0;
    size_t padding = gap / 2;
    return close.end + (padding < height / 10 ? padding : height / 10);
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

bool compact_strip_spaced_source_x(const CompactStrip *strip, double scale, double gap,
                                  double position, double *source) {
    if (!strip->count || scale <= 0 || position < 0) return false;
    for (size_t i = 0; i < strip->count; ++i) {
        const CompactStripSpan span = strip->spans[i];
        const double length = (span.end - span.start) * scale;
        if (position < length || (i + 1 == strip->count && position <= length)) {
            *source = span.start + position / scale;
            return true;
        }
        position -= length;
        if (position < gap) return false;
        position -= gap;
    }
    return false;
}

VerticalStrip compact_strip_vertical(const CompactStrip *strip, size_t source_height) {
    return compact_strip_vertical_scaled(strip, source_height, 1, INFINITY);
}

VerticalStrip compact_strip_vertical_scaled(const CompactStrip *strip, size_t source_height,
                                            double button_scale, double width_limit) {
    const VerticalControls controls = {.strip = *strip};
    return compact_strip_vertical_layout(&controls, source_height, button_scale, width_limit);
}

VerticalStrip compact_strip_vertical_layout(const VerticalControls *controls, size_t source_height,
                                             double button_scale, double width_limit) {
    return compact_strip_vertical_plate_layout(controls, source_height, button_scale, width_limit, 1, width_limit);
}

VerticalStrip compact_strip_vertical_plate_layout(const VerticalControls *controls, size_t source_height,
                                                   double button_scale, double width_limit,
                                                   double plate_scale, double plate_width_limit) {
    VerticalStrip vertical = {0};
    if (!source_height || width_limit <= 0 || button_scale <= 0) return vertical;
    const CompactStrip *strip = &controls->strip;
    double standard_width = source_height * (CompactStripVerticalWidthPercent / 100.0);
    vertical.width = fmin(standard_width, width_limit);
    for (size_t i = 0; i < strip->count; ++i) {
        const CompactStripSpan span = strip->spans[i];
        const size_t length = span.end - span.start;
        if (!length) continue;
        const uint64_t flag = UINT64_C(1) << i;
        const bool text = (flag & (controls->wide_labels | controls->bare_labels)) != 0;
        VerticalStripTile tile = {.source = span, .upright = text || vertical_button(span, source_height)};
        // Compact buttons keep their own orientation. Long continuous controls
        // use the vertical axis to preserve the entire native control.
        double width = tile.upright ? length : source_height;
        double height = tile.upright ? source_height : length;
        double target_width = text ? source_height * 3.25 : standard_width;
        double scale = tile.upright ? fmin(target_width / width, 1) * button_scale : 1;
        scale = fmin(scale, width_limit / width);
        tile.button_plate = (controls->button_plates & flag) != 0;
        tile.artwork_width = width * scale;
        tile.width = tile.button_plate ? fmin(tile.artwork_width * plate_scale, plate_width_limit) : tile.artwork_width;
        tile.height = height * scale;
        vertical.width = fmax(vertical.width, tile.width);
        tile.top = vertical.height;
        vertical.height = tile.top + tile.height;
        vertical.tiles[vertical.count++] = tile;
    }
    for (size_t i = 0; i < vertical.count; ++i) {
        vertical.tiles[i].x = (vertical.width - vertical.tiles[i].width) / 2;
    }
    return vertical;
}

bool compact_strip_vertical_source(const VerticalStrip *strip, double x, double y,
                                   double *source_x, double *source_y) {
    return compact_strip_vertical_spaced_source(strip, 0, x, y, source_x, source_y);
}

bool compact_strip_vertical_spaced_source(const VerticalStrip *strip, double gap, double x, double y,
                                          double *source_x, double *source_y) {
    for (size_t i = 0; i < strip->count; ++i) {
        const VerticalStripTile *tile = &strip->tiles[i];
        double top = tile->top + i * gap;
        if (y < top) return false;
        double bottom = top + tile->height;
        if (y > bottom || (y == bottom && i + 1 < strip->count)) continue;
        double artwork_x = tile->x + (tile->width - tile->artwork_width) / 2;
        double u = fmax(0, fmin(1, (x - artwork_x) / tile->artwork_width));
        if (tile->button_plate && tile->width != tile->artwork_width) {
            if (x < tile->x || x > tile->x + tile->width) return false;
            // A widened plate still clicks inside its original native key.
            const double inset = 0.125;
            u = fmax(inset, fmin(1 - inset, u));
        }
        double v = fmax(0, fmin(1, (y - top) / tile->height));
        *source_x = tile->source.start + (tile->source.end - tile->source.start) * (tile->upright ? u : v);
        *source_y = tile->upright ? 1 - v : u;
        return true;
    }
    return false;
}
