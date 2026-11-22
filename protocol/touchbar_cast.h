#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    TOUCHBAR_CAST_WIDTH = 112,
    TOUCHBAR_CAST_HEIGHT = 128,
    TOUCHBAR_CAST_FRAME_BYTES = TOUCHBAR_CAST_WIDTH * TOUCHBAR_CAST_HEIGHT / 8,
    TOUCHBAR_CAST_COLOR_WIDTH = 240,
    TOUCHBAR_CAST_COLOR_HEIGHT = 320,
    TOUCHBAR_CAST_COLOR_ROWS = 3,
    TOUCHBAR_CAST_COLOR_STRIDE = TOUCHBAR_CAST_COLOR_WIDTH * 2,
    TOUCHBAR_CAST_COLOR_BAND_BYTES = TOUCHBAR_CAST_COLOR_ROWS * TOUCHBAR_CAST_COLOR_STRIDE,
    TOUCHBAR_CAST_COLOR_BAND_META = 4,
    TOUCHBAR_CAST_PACKED_ROWS = 16,
    TOUCHBAR_CAST_PACKED_META = 5,
    TOUCHBAR_CAST_REGION_META = 7,
    TOUCHBAR_CAST_PIPE_WINDOW = 4,
    TOUCHBAR_CAST_PIPE_WINDOW_BYTES = 1920,
    TOUCHBAR_CAST_COLOR_PAYLOAD_BYTES = TOUCHBAR_CAST_COLOR_BAND_META + TOUCHBAR_CAST_COLOR_BAND_BYTES,
    TOUCHBAR_CAST_COLOR_BANDS = (TOUCHBAR_CAST_COLOR_HEIGHT + TOUCHBAR_CAST_COLOR_ROWS - 1) / TOUCHBAR_CAST_COLOR_ROWS,
    TOUCHBAR_CAST_COLOR_FRAME_BYTES = TOUCHBAR_CAST_COLOR_BANDS * TOUCHBAR_CAST_COLOR_BAND_BYTES,
    TOUCHBAR_CAST_RAW_MAX = TOUCHBAR_CAST_FRAME_BYTES + 8,
    TOUCHBAR_CAST_WIRE_MAX = TOUCHBAR_CAST_RAW_MAX + TOUCHBAR_CAST_RAW_MAX / 254 + 3,
};

typedef enum {
    TOUCHBAR_CAST_HELLO = 1,
    TOUCHBAR_CAST_FRAME = 2,
    TOUCHBAR_CAST_HELLO_COLOR = 3,
    TOUCHBAR_CAST_COLOR_BAND = 4,
    TOUCHBAR_CAST_HELLO_FAST = 5,
    TOUCHBAR_CAST_COLOR_PACKED = 6,
    TOUCHBAR_CAST_HELLO_PIPE = 7,
    TOUCHBAR_CAST_COLOR_REGION = 8,
} touchbar_cast_kind_t;

typedef struct {
    uint8_t bytes[TOUCHBAR_CAST_WIRE_MAX];
    size_t length;
    bool overflow;
} touchbar_cast_decoder_t;

typedef struct {
    touchbar_cast_kind_t kind;
    // MSB-first monochrome or big-endian RGB565, top to bottom. Valid until the next decode.
    const uint8_t *pixels;
    uint16_t sequence;
    uint16_t row;
    uint8_t rows;
    uint8_t column;
    uint8_t columns;
    size_t pixel_bytes;
} touchbar_cast_packet_t;

// Wire format: zero, COBS("TB", version, kind, payload, CRC32 LE), zero.
// An extra leading delimiter abandons any partial packet left by a disconnect.
// Color band payload: LE sequence, LE panel row, three rows of big-endian RGB565.
// The last band is padded to three rows. ACK each band after the LCD transfer.
size_t touchbar_cast_encode(touchbar_cast_kind_t kind, const uint8_t *pixels,
                            uint8_t *wire, size_t capacity);
// Lossless RGB565 PackBits. A block is rejected if it does not fit one packet.
size_t touchbar_cast_encode_packed(uint16_t sequence, uint16_t row, uint8_t rows,
                                  const uint8_t *rgb565, uint8_t *wire, size_t capacity);
// Region coordinates are panel pixels. Horizontal bounds are even so each DMA
// row has a multiple of four bytes. The source is the first full-width row.
size_t touchbar_cast_encode_region(uint16_t sequence, uint16_t row, uint8_t rows,
                                  uint8_t column, uint8_t columns, const uint8_t *rgb565,
                                  uint8_t *wire, size_t capacity);
// Find the even-aligned bounds of changes across consecutive full-width rows.
bool touchbar_cast_dirty_span(const uint8_t *current, const uint8_t *previous,
                              uint8_t rows, uint8_t *column, uint8_t *columns);
bool touchbar_cast_unpack(const uint8_t *packed, size_t packed_size, uint8_t *rgb565, size_t rgb_size);
bool touchbar_cast_feed(touchbar_cast_decoder_t *decoder, uint8_t byte,
                        touchbar_cast_packet_t *packet);

#define TOUCHBAR_CAST_READY "FOLOTOY TOUCHBAR 1 READY"
#define TOUCHBAR_CAST_LIVE  "FOLOTOY TOUCHBAR 1 LIVE"
#define TOUCHBAR_CAST_READY_COLOR "FOLOTOY TOUCHBAR 1 COLOR"
#define TOUCHBAR_CAST_READY_FAST "FOLOTOY TOUCHBAR 1 FAST"
#define TOUCHBAR_CAST_READY_PIPE "FOLOTOY TOUCHBAR 1 PIPE"
#define TOUCHBAR_CAST_BAND_ACK "FOLOTOY TOUCHBAR 1 BAND "

#ifdef __cplusplus
}
#endif
