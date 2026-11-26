#include "touchbar_cast.h"

#include <assert.h>
#include <string.h>

static touchbar_cast_decoder_t decoder;

static unsigned feed(const uint8_t *wire, size_t length, touchbar_cast_packet_t *packet) {
    unsigned matches = 0;
    for (size_t i = 0; i < length; ++i) matches += touchbar_cast_feed(&decoder, wire[i], packet);
    return matches;
}

static void test_widescreen(void) {
    uint8_t wire[TOUCHBAR_CAST_WIRE_MAX];
    uint8_t current[2 * TOUCHBAR_CAST_WIDE_STRIDE] = {0};
    uint8_t previous[sizeof current] = {0}, output[sizeof current];
    touchbar_cast_packet_t packet = {0};
    size_t length = touchbar_cast_encode(TOUCHBAR_CAST_HELLO_WIDE, NULL, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 1 && packet.kind == TOUCHBAR_CAST_HELLO_WIDE);
    uint16_t x = 0, columns = 0;
    assert(!touchbar_cast_wide_dirty_span(current, previous, 2, &x, &columns));
    current[2 * 511] = 0xf8;
    current[TOUCHBAR_CAST_WIDE_STRIDE + 2 * 639 + 1] = 0x1f;
    assert(touchbar_cast_wide_dirty_span(current, previous, 2, &x, &columns));
    assert(x == 510 && columns == 130);
    length = touchbar_cast_encode_wide_region(0xfffe, 170, 2, x, columns, current, wire, sizeof wire);
    assert(length && feed(wire, length, &packet) == 1);
    assert(packet.kind == TOUCHBAR_CAST_WIDE_REGION && packet.sequence == 0xfffe);
    assert(packet.row == 170 && packet.rows == 2 && packet.column == 510 && packet.columns == 130);
    assert(touchbar_cast_unpack(packet.pixels, packet.pixel_bytes, output, 2 * columns * 2));
    assert(!memcmp(output, current + x * 2, columns * 2));
    assert(!memcmp(output + columns * 2, current + TOUCHBAR_CAST_WIDE_STRIDE + x * 2, columns * 2));
    assert(!touchbar_cast_encode_wide_region(0, 171, 2, x, columns, current, wire, sizeof wire));
    assert(!touchbar_cast_encode_wide_region(0, 170, 2, x, columns + 2, current, wire, sizeof wire));
    assert(!touchbar_cast_encode_wide_region(0, 170, 2, x + 1, columns - 2, current, wire, sizeof wire));

    // Even a completely different 640-pixel scanline fits the old byte-credit window.
    for (unsigned i = 0; i < TOUCHBAR_CAST_WIDE_WIDTH; ++i) {
        current[2 * i] = (uint8_t)(i >> 8);
        current[2 * i + 1] = (uint8_t)i;
    }
    length = touchbar_cast_encode_wide_region(1, 0, 1, 0, TOUCHBAR_CAST_WIDE_WIDTH, current, wire, sizeof wire);
    assert(length && length < TOUCHBAR_CAST_PIPE_WINDOW_BYTES && feed(wire, length, &packet) == 1);
    assert(touchbar_cast_unpack(packet.pixels, packet.pixel_bytes, output, TOUCHBAR_CAST_WIDE_STRIDE));
    assert(!memcmp(output, current, TOUCHBAR_CAST_WIDE_STRIDE));

    const uint8_t sequence[] = {0xff, 0xff};
    length = touchbar_cast_encode(TOUCHBAR_CAST_WIDE_PRESENT, sequence, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 1);
    assert(packet.kind == TOUCHBAR_CAST_WIDE_PRESENT && packet.sequence == 0xffff && !packet.pixel_bytes);
}

int main(void) {
    test_widescreen();
    uint8_t wire[TOUCHBAR_CAST_WIRE_MAX], pixels[TOUCHBAR_CAST_FRAME_BYTES];
    touchbar_cast_packet_t packet = {0};
    size_t length = touchbar_cast_encode(TOUCHBAR_CAST_HELLO, NULL, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 1);
    assert(packet.kind == TOUCHBAR_CAST_HELLO && !packet.pixels);

    for (unsigned pattern = 0; pattern < 3; ++pattern) {
        for (size_t i = 0; i < sizeof pixels; ++i)
            pixels[i] = pattern == 0 ? (uint8_t)i : pattern == 1 ? 0xff : 0;
        length = touchbar_cast_encode(TOUCHBAR_CAST_FRAME, pixels, wire, sizeof wire);
        assert(length && length <= sizeof wire && !wire[0] && !wire[length - 1]);
        assert(feed(wire, length / 2, &packet) == 0);
        assert(feed(wire, length, &packet) == 1);
        assert(packet.kind == TOUCHBAR_CAST_FRAME && !memcmp(packet.pixels, pixels, sizeof pixels));

        uint8_t crc_byte = wire[length - 2];
        wire[length - 2] = crc_byte == 1 ? 2 : 1;
        assert(feed(wire, length, &packet) == 0);
        wire[length - 2] = crc_byte;
        for (size_t i = 0; i < sizeof wire + 30; ++i)
            assert(!touchbar_cast_feed(&decoder, 1, &packet));
        assert(feed(wire, length, &packet) == 1);
    }
    length = touchbar_cast_encode(TOUCHBAR_CAST_HELLO_COLOR, NULL, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 1 && packet.kind == TOUCHBAR_CAST_HELLO_COLOR);
    uint8_t band[TOUCHBAR_CAST_COLOR_PAYLOAD_BYTES] = {0x34, 0x12, 0x3e, 0x01};
    for (size_t i = TOUCHBAR_CAST_COLOR_BAND_META; i < sizeof band; ++i) band[i] = (uint8_t)i;
    length = touchbar_cast_encode(TOUCHBAR_CAST_COLOR_BAND, band, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 1 && packet.kind == TOUCHBAR_CAST_COLOR_BAND);
    assert(packet.row == 318 && packet.sequence == 0x1234);
    assert(!memcmp(packet.pixels, band + TOUCHBAR_CAST_COLOR_BAND_META, TOUCHBAR_CAST_COLOR_BAND_BYTES));
    band[2] = 0x40; // Row 320 falls outside the display.
    length = touchbar_cast_encode(TOUCHBAR_CAST_COLOR_BAND, band, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 0);
    band[2] = 0x3f; // Row 319 is inside the screen but is not the start of a band.
    length = touchbar_cast_encode(TOUCHBAR_CAST_COLOR_BAND, band, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 0);
    length = touchbar_cast_encode(TOUCHBAR_CAST_HELLO_FAST, NULL, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 1 && packet.kind == TOUCHBAR_CAST_HELLO_FAST);
    uint8_t rgb565[TOUCHBAR_CAST_PACKED_ROWS * TOUCHBAR_CAST_COLOR_STRIDE];
    uint8_t expanded[sizeof rgb565];
    for (size_t i = 0; i < sizeof rgb565; i += 2) { rgb565[i] = 0xf8; rgb565[i + 1] = 0; }
    length = touchbar_cast_encode_packed(0x1234, 304, 16, rgb565, wire, sizeof wire);
    assert(length && length < 120 && feed(wire, length, &packet) == 1);
    assert(packet.kind == TOUCHBAR_CAST_COLOR_PACKED && packet.rows == 16);
    assert(packet.row == 304 && packet.sequence == 0x1234);
    assert(touchbar_cast_unpack(packet.pixels, packet.pixel_bytes, expanded, sizeof expanded));
    assert(!memcmp(rgb565, expanded, sizeof rgb565));
    assert(!touchbar_cast_unpack(packet.pixels, packet.pixel_bytes - 1, expanded, sizeof expanded));
    assert(!touchbar_cast_unpack(packet.pixels, packet.pixel_bytes, expanded, sizeof expanded - 2));
    assert(!touchbar_cast_encode_packed(0, 305, 16, rgb565, wire, sizeof wire));

    for (size_t i = 0; i < sizeof rgb565 / 2; ++i) {
        rgb565[i * 2] = (uint8_t)i;
        rgb565[i * 2 + 1] = (uint8_t)(i >> 8);
    }
    assert(!touchbar_cast_encode_packed(0, 0, 16, rgb565, wire, sizeof wire));
    length = touchbar_cast_encode_packed(2, 1, 3, rgb565, wire, sizeof wire);
    assert(length && feed(wire, length, &packet) == 1);
    assert(packet.row == 1 && packet.rows == 3);
    assert(touchbar_cast_unpack(packet.pixels, packet.pixel_bytes, expanded, TOUCHBAR_CAST_COLOR_BAND_BYTES));
    assert(!memcmp(rgb565, expanded, TOUCHBAR_CAST_COLOR_BAND_BYTES));

    length = touchbar_cast_encode(TOUCHBAR_CAST_HELLO_PIPE, NULL, wire, sizeof wire);
    assert(feed(wire, length, &packet) == 1 && packet.kind == TOUCHBAR_CAST_HELLO_PIPE);
    uint8_t previous[sizeof rgb565];
    memcpy(previous, rgb565, sizeof previous);
    uint8_t column = 0, columns = 0;
    assert(!touchbar_cast_dirty_span(rgb565, previous, 16, &column, &columns));
    rgb565[2 * 237] ^= 0xf8;
    rgb565[TOUCHBAR_CAST_COLOR_STRIDE + 2 * 239 + 1] ^= 0x1f;
    assert(touchbar_cast_dirty_span(rgb565, previous, 2, &column, &columns));
    assert(column == 236 && columns == 4);
    length = touchbar_cast_encode_region(0xffff, 318, 2, column, columns, rgb565, wire, sizeof wire);
    assert(length && length < 64 && feed(wire, length, &packet) == 1);
    assert(packet.kind == TOUCHBAR_CAST_COLOR_REGION && packet.sequence == 0xffff);
    assert(packet.row == 318 && packet.rows == 2 && packet.column == 236 && packet.columns == 4);
    assert(touchbar_cast_unpack(packet.pixels, packet.pixel_bytes, expanded, 16));
    assert(!memcmp(rgb565 + 2 * column, expanded, 8));
    assert(!memcmp(rgb565 + TOUCHBAR_CAST_COLOR_STRIDE + 2 * column, expanded + 8, 8));
    assert(!touchbar_cast_encode_region(0, 319, 2, column, columns, rgb565, wire, sizeof wire));
    assert(!touchbar_cast_encode_region(0, 318, 2, column + 1, columns, rgb565, wire, sizeof wire));
    assert(!touchbar_cast_encode_region(0, 318, 2, column, columns + 2, rgb565, wire, sizeof wire));
    assert(!touchbar_cast_encode_region(0, 318, 2, column, 0, rgb565, wire, sizeof wire));
    rgb565[0] ^= 0xf8;
    assert(touchbar_cast_dirty_span(rgb565, previous, 2, &column, &columns));
    assert(column == 0 && columns == TOUCHBAR_CAST_COLOR_WIDTH);
    return 0;
}
