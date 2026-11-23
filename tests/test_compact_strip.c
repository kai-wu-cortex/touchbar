#include "CompactStrip.h"

#include <assert.h>
#include <math.h>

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

static void draw_fixture_rect(uint8_t *rgba, size_t stride, size_t x, size_t y,
                              size_t width, size_t height, uint8_t luminance) {
    for (size_t row = y; row < y + height; ++row) {
        for (size_t column = x; column < x + width; ++column) {
            uint8_t *pixel = rgba + row * stride + column * 4;
            pixel[0] = pixel[1] = pixel[2] = luminance;
            pixel[3] = 255;
        }
    }
}

static void test_vertical_segmented_scroll(void) {
    enum { FrameWidth = 1230, FrameHeight = 60, FrameStride = 4 * FrameWidth };
    uint8_t pixels[FrameHeight * FrameStride] = {0};
    draw_fixture_rect(pixels, FrameStride, 0, 0, 480, FrameHeight, 68);
    draw_fixture_rect(pixels, FrameStride, 0, 0, 120, FrameHeight, 160);
    for (size_t i = 0; i < 4; ++i)
        draw_fixture_rect(pixels, FrameStride, i * 120 + 44, 16, 32, 27, i ? 130 : 196);
    draw_fixture_rect(pixels, FrameStride, 119, 13, 1, 12, 68);
    draw_fixture_rect(pixels, FrameStride, 500, 19, 104, 24, 127);

    for (size_t x = 622; x < 712; ++x) {
        uint8_t shade = x < 662 ? 17 + (uint8_t)(x - 622) : 68;
        draw_fixture_rect(pixels, FrameStride, x, 0, 1, FrameHeight, shade);
    }
    draw_fixture_rect(pixels, FrameStride, 726, 0, 290, FrameHeight, 68);
    draw_fixture_rect(pixels, FrameStride, 816, 17, 110, 27, 248);
    for (size_t x = 1030; x < 1130; ++x) {
        uint8_t shade = x > 1090 ? 18 + (uint8_t)(1130 - x) : 68;
        draw_fixture_rect(pixels, FrameStride, x, 0, 1, FrameHeight, shade);
    }
    draw_fixture_rect(pixels, FrameStride, 1170, 0, 60, FrameHeight, 68);

    const CompactStrip source = {
        .spans = {{0, 480}, {500, 604}, {622, 712}, {726, 1016}, {1030, 1130}, {1170, 1230}},
        .count = 6, .width = 1124,
    };
    VerticalControls controls = compact_strip_vertical_controls(&source, pixels, FrameWidth, FrameHeight, FrameStride);
    assert(controls.strip.count == 7);
    assert(controls.strip.spans[0].end == 120 && controls.strip.spans[3].start == 360);
    assert(controls.bare_labels == (UINT64_C(1) << 4));
    assert(controls.wide_labels == (UINT64_C(1) << 5));
    assert(controls.strip.spans[5].start == 726 && controls.strip.spans[5].end == 1016);
    assert(controls.native_scroll.start == 622 && controls.native_scroll.end == 1130);
    VerticalStrip vertical = compact_strip_vertical_layout(&controls, FrameHeight, 1, 195);
    assert(vertical.tiles[1].upright && vertical.tiles[4].upright && vertical.tiles[5].upright);
    assert(vertical.tiles[5].width == 195);
    double source_x, source_y;
    assert(compact_strip_vertical_source(&vertical, vertical.width / 2,
                                         vertical.tiles[5].top + vertical.tiles[5].height / 2, &source_x, &source_y));
    assert(source_x == 871 && fabs(source_y - 0.5) < 1e-9);
}

static void test_vertical_button_backplates(void) {
    enum { FrameWidth = 520, FrameHeight = 60, FrameStride = 4 * FrameWidth };
    uint8_t pixels[FrameHeight * FrameStride] = {0};
    draw_fixture_rect(pixels, FrameStride, 3, 0, 96, FrameHeight, 68);
    draw_fixture_rect(pixels, FrameStride, 40, 22, 20, 16, 255);
    draw_fixture_rect(pixels, FrameStride, 39, 23, 1, 1, 161);
    draw_fixture_rect(pixels, FrameStride, 3, 0, 5, 5, 32);
    // Colored candidates and long sliders use their full native texture.
    draw_fixture_rect(pixels, FrameStride, 125, 0, 99, FrameHeight, 68);
    for (size_t y = 0; y < FrameHeight; ++y) {
        for (size_t x = 125; x < 224; ++x) pixels[y * FrameStride + x * 4] = 43;
    }
    draw_fixture_rect(pixels, FrameStride, 267, 22, 248, 16, 80);

    const CompactStrip source = {.spans = {{3, 99}, {125, 224}, {267, 515}}, .count = 3, .width = 443};
    VerticalControls controls = compact_strip_vertical_controls(&source, pixels, FrameWidth, FrameHeight, FrameStride);
    assert(controls.strip.count == 3 && controls.button_plates == 1 && controls.plate_shades[0] == 68);
    const VerticalStrip normal = compact_strip_vertical_layout(&controls, FrameHeight, 1, 170);
    const VerticalStrip narrow = compact_strip_vertical_plate_layout(&controls, FrameHeight, 1, 170, 0.65, 170);
    const VerticalStrip wide = compact_strip_vertical_plate_layout(&controls, FrameHeight, 1, 170, 1.8, 170);
    assert(normal.tiles[0].width == 96 && fabs(narrow.tiles[0].width - 62.4) < 1e-9 && wide.tiles[0].width == 170);
    assert(narrow.tiles[0].artwork_width == normal.tiles[0].artwork_width);
    assert(wide.tiles[0].artwork_width == normal.tiles[0].artwork_width);
    assert(wide.tiles[0].height == normal.tiles[0].height && narrow.height == normal.height);
    assert(wide.tiles[1].width == normal.tiles[1].width && narrow.tiles[2].width == normal.tiles[2].width);
    const VerticalStrip limited = compact_strip_vertical_plate_layout(&controls, FrameHeight, 1, 75, 1.8, 135);
    assert(limited.tiles[0].width == 135 && limited.tiles[0].artwork_width == 75);
    double source_x, source_y;
    assert(compact_strip_vertical_source(&wide, 169, 30, &source_x, &source_y));
    assert(source_x >= 3 && source_x < 99 && source_y == 0.5);
    assert(compact_strip_vertical_source(&narrow, narrow.width / 2, 30, &source_x, &source_y));
    assert(source_x == 51 && source_y == 0.5);

    assert(!compact_strip_vertical_source(&narrow, 1, 30, &source_x, &source_y));
    compact_strip_extract_button_artwork(&controls, pixels, FrameWidth, FrameHeight, FrameStride, true);
    assert(pixels[4 * 3 + 3] == 0 && pixels[4 * 28 + 3] == 0);
    assert(pixels[22 * FrameStride + 4 * 40 + 3] == 255);
    assert(pixels[23 * FrameStride + 4 * 39 + 3] == 127);
    assert(pixels[22 * FrameStride + 4 * 160 + 3] == 0);
    assert(pixels[22 * FrameStride + 4 * 300 + 3] == 0);
}

static void test_passport_row_layout(void) {
    const CompactStrip strip = {
        .spans = {{20, 100}, {106, 178}, {680, 790}, {805, 925}, {940, 1080}},
        .count = 5, .width = 522,
    };
    PassportRows rows = compact_strip_passport_rows(&strip, 60, 228, 300, 6);
    assert(rows.count > 1 && rows.count <= strip.count);
    assert(rows.spans[0].start == 20 && rows.spans[rows.count - 1].end == 1080);
    size_t item = 0, widest = 0;
    for (size_t row = 0; row < rows.count; ++row) {
        CompactStripSpan span = rows.spans[row];
        assert(span.start == strip.spans[item].start);
        size_t width = span.end - span.start;
        if (width > widest) widest = width;
        while (item < strip.count && strip.spans[item].end < span.end) ++item;
        assert(item < strip.count && strip.spans[item].end == span.end);
        ++item;
    }
    assert(item == strip.count && rows.widest == widest && rows.scale_width == widest && widest < 500);

    const CompactStrip slider = {.spans = {{120, 880}}, .count = 1, .width = 760};
    rows = compact_strip_passport_rows(&slider, 60, 228, 300, 6);
    assert(rows.count == 1 && rows.widest == 760 && rows.spans[0].start == 120 && rows.spans[0].end == 880);
    const CompactStrip wide_and_short = {
        .spans = {{20, 100}, {120, 880}, {900, 1040}}, .count = 3, .width = 980,
    };
    rows = compact_strip_passport_rows(&wide_and_short, 60, 228, 300, 6);
    assert(rows.count == 3 && rows.widest == 760 && rows.scale_width < rows.widest);
    assert(rows.spans[1].start == 120 && rows.spans[1].end == 880);
    const CompactStrip blank = {0};
    assert(compact_strip_passport_rows(&blank, 60, 228, 300, 6).count == 0);
}

int main(void) {
    test_passport_row_layout();
    test_vertical_segmented_scroll();
    test_vertical_button_backplates();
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

    draw(rgba, 0, Width, 0, 255);
    draw(rgba, 4, 16, 180, 255);
    draw(rgba, 22, 58, 28, 255);
    draw(rgba, 60, 93, 28, 255); // An internal suggestion divider must stay together.
    draw(rgba, 99, 116, 180, 255);
    strip = compact_strip_find(rgba, Width, Height, Stride);
    CompactStrip groups = compact_strip_groups(rgba, Width, Height, Stride);
    assert(groups.count == 3 && groups.spans[1].start == 21 && groups.spans[1].end == 94);
    DockStripSplit dock = compact_strip_split_dock(&groups, &strip, Width, 21, 24);
    assert(dock.leftEnd == 17 && dock.rightStart == 98);
    CompactStrip middle = compact_strip_clip(&strip, dock.leftEnd, dock.rightStart);
    assert(compact_strip_source_x(&middle, 43) == 60);
    const CompactStripSpan zones[3] = {{dock.leftEnd, dock.rightStart}, {0, dock.leftEnd}, {dock.rightStart, Width}};
    const CompactStrip arranged = compact_strip_select(&strip, zones);
    assert(arranged.width == strip.width && arranged.count == 3);
    assert(compact_strip_source_x(&arranged, 43) == 60);
    assert(compact_strip_source_x(&arranged, middle.width + 5) == 6);
    assert(compact_strip_source_x(&arranged, middle.width + 16 + 6) == 104);
    assert(compact_strip_source_x(&arranged, arranged.width) == 119);
    dock = compact_strip_split_dock(&groups, &strip, Width, 10, 24);
    assert(dock.leftEnd == 0 && dock.rightStart == 98);

    draw(rgba, 20, 96, 0, 255);
    strip = compact_strip_find(rgba, Width, Height, Stride);
    groups = compact_strip_groups(rgba, Width, Height, Stride);
    dock = compact_strip_split_dock(&groups, &strip, Width, 21, 24);
    assert(dock.leftEnd == dock.rightStart);
    draw(rgba, 0, 20, 0, 255);
    strip = compact_strip_find(rgba, Width, Height, Stride);
    groups = compact_strip_groups(rgba, Width, Height, Stride);
    dock = compact_strip_split_dock(&groups, &strip, Width, 21, 24);
    assert(dock.leftEnd == 0 && dock.rightStart == 0);

    const CompactStrip emoji = {
        .spans = {{41, 87}, {159, 305}, {334, 435}, {467, 522}, {546, 604}, {629, 682},
                  {715, 762}, {794, 849}, {874, 932}, {965, 1005}, {1038, 1096},
                  {1121, 1177}, {1203, 1260}, {1285, 1341}, {1375, 1417}, {1455, 1499},
                  {1546, 1574}, {1612, 1670}, {1703, 1744}, {1780, 1828}, {1859, 1915},
                  {1940, 1997}, {2022, 2080}, {2104, 2162}}, .count = 24,
    };
    const size_t close = compact_strip_picker_close_end(&emoji, 2170, 60);
    assert(close == 93);
    CompactStrip picker = compact_strip_clip(&emoji, close, 2170);
    CompactStrip shortcut = compact_strip_clip(&emoji, 0, close);
    assert(picker.count == 23 && picker.spans[0].start == 159);
    assert(shortcut.count == 1 && shortcut.spans[0].start == 41);
    const CompactStrip expanded_categories = {
        .spans = {{209, 255}, {303, 1171}, {1203, 1260}, {1285, 1341}, {1375, 1417},
                  {1455, 1499}, {1546, 1574}, {1612, 1670}, {1703, 1744}, {1749, 1752},
                  {1780, 1828}, {1859, 1915}, {1940, 1997}, {2022, 2080}, {2104, 2162}},
        .count = 15,
    };
    const size_t category_cut = compact_strip_picker_close_end(&expanded_categories, 2170, 60);
    assert(category_cut == 261);
    CompactStrip category_row = compact_strip_clip(&expanded_categories, category_cut, 2170);
    assert(category_row.spans[0].start == 303 && category_row.spans[0].end == 1171);
    CompactStrip outside_picker = expanded_categories;
    outside_picker.spans[1].start = 480;
    assert(compact_strip_picker_close_end(&outside_picker, 2170, 60) == 0);
    CompactStrip with_controls = emoji;
    with_controls.spans[15] = (CompactStripSpan){1561, 2170};
    with_controls.count = 16;
    assert(compact_strip_picker_close_end(&with_controls, 2170, 60) == 0);

    draw(rgba, 0, Width, 0, 255);
    draw(rgba, 10, 76, 68, 255);
    draw(rgba, 31, 35, 55, 255); // A narrow divider between adjoining native keys.
    draw(rgba, 80, 96, 68, 255);
    groups = compact_strip_groups(rgba, Width, Height, Stride);
    const CompactStripCuts cuts = compact_strip_button_cuts(rgba, Width, Height, Stride, &groups);
    assert(cuts.count == 2 && cuts.positions[0] == 33 && cuts.positions[1] == 78);
    strip = compact_strip_find(rgba, Width, Height, Stride);
    const CompactStrip refined = compact_strip_refine(&strip, &cuts);
    assert(refined.count == 3 && refined.width == strip.width);
    double source = 0;
    assert(compact_strip_spaced_source_x(&refined, 0.5, 5, 12, &source) && source == 31);
    assert(!compact_strip_spaced_source_x(&refined, 0.5, 5, 15, &source));
    assert(compact_strip_spaced_source_x(&refined, 0.5, 5, 19, &source) && source == 35);

    const CompactStrip uneven = {
        .spans = {{0, 48}, {100, 196}, {400, 1000}},
        .count = 3, .width = 744,
    };
    const CompactStripCuts shortcut_cuts = {.positions = {520, 640, 760, 880}, .count = 4};
    DockStripBalance balance = {
        .interaction = {100, 196}, .leading = {0, 48}, .trailing = {400, 1000},
        .scale = 0.5, .left_capacity = 220, .right_capacity = 240, .source_height = 60,
    };
    CompactStripSpan transfer = compact_strip_balance_dock(&uneven, &shortcut_cuts, &balance);
    assert(transfer.start == 400 && transfer.end == 640);
    balance.previous = (CompactStripSpan){520, 760};
    transfer = compact_strip_balance_dock(&uneven, &shortcut_cuts, &balance);
    assert(transfer.start == 520 && transfer.end == 760);
    balance.left_capacity = 177;
    balance.spacing = 6;
    transfer = compact_strip_balance_dock(&uneven, &shortcut_cuts, &balance);
    assert(transfer.end - transfer.start == 120);
    balance.left_capacity = 90;
    assert(compact_strip_balance_dock(&uneven, &shortcut_cuts, &balance).end == 0);
    balance.left_capacity = 220;
    balance.spacing = 0;
    balance.trailing.end = 440;
    assert(compact_strip_balance_dock(&uneven, &shortcut_cuts, &balance).end == 0);

    // A narrow right-side chevron stays with Esc when the left has no content.
    CompactStripCuts chevron_cuts = {.positions = {434, 554, 674, 794, 914}, .count = 5};
    balance.interaction = (CompactStripSpan){0};
    balance.trailing.end = 1000;
    transfer = compact_strip_balance_dock(&uneven, &chevron_cuts, &balance);
    assert(transfer.start >= 434 && transfer.end > transfer.start);

    const CompactStrip verticalSource = {
        .spans = {{0, 129}, {159, 200}, {300, 620}},
        .count = 3, .width = 490,
    };
    const VerticalStrip vertical = compact_strip_vertical(&verticalSource, 60);
    assert(vertical.width == 105 && vertical.count == 3);
    assert(vertical.tiles[0].upright && vertical.tiles[1].upright && !vertical.tiles[2].upright);
    const VerticalStripTile first = vertical.tiles[0], second = vertical.tiles[1], third = vertical.tiles[2];
    assert(first.top == 0 && second.height == 60 && third.height == 320);
    assert(second.top == first.height);
    assert(third.top == second.top + second.height);
    assert(vertical.height == third.top + third.height);
    double sourceY;
    assert(compact_strip_vertical_source(&vertical, 52.5, first.height / 2, &source, &sourceY));
    assert(fabs(source - 64.5) < 1e-9 && fabs(sourceY - 0.5) < 1e-9);
    assert(compact_strip_vertical_source(&vertical, 52.5, second.top, &source, &sourceY));
    assert(fabs(source - 179.5) < 1e-9 && sourceY == 1);
    assert(compact_strip_vertical_source(&vertical, 52.5, second.top + second.height / 2, &source, &sourceY));
    assert(fabs(source - 179.5) < 1e-9 && fabs(sourceY - 0.5) < 1e-9);
    assert(compact_strip_vertical_source(&vertical, 37.5, third.top + 80, &source, &sourceY));
    assert(fabs(source - 380) < 1e-9 && fabs(sourceY - 0.25) < 1e-9);

    const VerticalStrip enlarged = compact_strip_vertical_scaled(&verticalSource, 60, 1.5, 120);
    assert(enlarged.width == 120 && enlarged.tiles[0].width == 120);
    assert(enlarged.tiles[1].width == 61.5 && enlarged.tiles[1].height == 90);
    assert(enlarged.tiles[2].width == third.width && enlarged.tiles[2].height == third.height);
    const double gap = 8;
    assert(!compact_strip_vertical_spaced_source(&enlarged, gap, 60, enlarged.tiles[1].top + gap / 2,
                                                  &source, &sourceY));
    assert(compact_strip_vertical_spaced_source(&enlarged, gap, 60, enlarged.tiles[1].top + gap + 45,
                                                 &source, &sourceY));
    assert(fabs(source - 179.5) < 1e-9 && fabs(sourceY - 0.5) < 1e-9);
    assert(compact_strip_vertical_spaced_source(&enlarged, gap, 60, enlarged.tiles[2].top + 2 * gap + 80,
                                                 &source, &sourceY));
    assert(fabs(source - 380) < 1e-9 && fabs(sourceY - 0.5) < 1e-9);
    const VerticalStrip narrow = compact_strip_vertical_scaled(&verticalSource, 60, 1, 45);
    assert(narrow.width == 45 && narrow.tiles[2].height == 240);
    assert(narrow.tiles[1].width == second.width && narrow.tiles[1].height == second.height);

    // Two native plates have different amounts of black padding in the capture.
    draw(rgba, 0, Width, 0, 255);
    draw(rgba, 5, 27, 52, 255);
    draw(rgba, 30, 52, 52, 255);
    const CompactStrip padded_buttons = {.spans = {{0, 30}, {30, 55}}, .count = 2, .width = 55};
    const CompactStrip aligned_buttons = compact_strip_trim_vertical_buttons(&padded_buttons, rgba, Width, Height, Stride);
    assert(aligned_buttons.width == 44 && aligned_buttons.count == 2);
    assert(aligned_buttons.spans[0].start == 5 && aligned_buttons.spans[0].end == 27);
    assert(aligned_buttons.spans[1].start == 30 && aligned_buttons.spans[1].end == 52);
    const VerticalStrip aligned_column = compact_strip_vertical(&aligned_buttons, Height);
    assert(aligned_column.tiles[0].x == aligned_column.tiles[1].x);
    assert(aligned_column.tiles[0].width == aligned_column.tiles[1].width);
    assert(compact_strip_vertical_source(&aligned_column, aligned_column.width / 2,
                                         aligned_column.tiles[1].top + Height / 2, &source, &sourceY));
    assert(source == 41 && sourceY == 0.5);
    const CompactStrip long_control = {.spans = {{0, Width}}, .count = 1, .width = Width};
    const CompactStrip preserved = compact_strip_trim_vertical_buttons(&long_control, rgba, Width, Height, Stride);
    assert(preserved.spans[0].start == 0 && preserved.spans[0].end == Width);

    draw(rgba, 0, Width, 0, 255);
    draw(rgba, 5, 118, 52, 255);
    for (size_t y = 0; y < Height; ++y) {
        for (size_t x = 5; x < 118; ++x) {
            rgba[y * Stride + x * 4 + 1] = 66;
            rgba[y * Stride + x * 4 + 2] = 78;
        }
    }
    draw(rgba, 19, 27, 245, 255);
    draw(rgba, 51, 61, 245, 255);
    draw(rgba, 85, 93, 245, 255);
    groups = compact_strip_groups(rgba, Width, Height, Stride);
    const CompactStripCuts noDividers = {0};
    const CompactStripCuts candidates = compact_strip_candidate_cuts(rgba, Width, Height, Stride, &groups, &noDividers);
    assert(candidates.count == 2);
    const CompactStrip candidateTiles = compact_strip_refine(&groups, &candidates);
    const VerticalStrip candidateColumn = compact_strip_vertical(&candidateTiles, Height);
    assert(candidateColumn.count == 3);
    assert(candidateColumn.tiles[0].upright && candidateColumn.tiles[1].upright && candidateColumn.tiles[2].upright);
    return 0;
}
