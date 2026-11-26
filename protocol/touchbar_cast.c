#include "touchbar_cast.h"
#include <string.h>
#ifdef ESP_PLATFORM
#include "esp_rom_crc.h"
#endif

static uint32_t crc_byte(uint32_t crc, uint8_t byte) {
    static const uint32_t nibble[16] = {
        0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac,
        0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
        0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c,
        0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c,
    };
    crc ^= byte;
    crc = (crc >> 4) ^ nibble[crc & 15];
    return (crc >> 4) ^ nibble[crc & 15];
}

_Static_assert(TOUCHBAR_CAST_COLOR_PAYLOAD_BYTES <= TOUCHBAR_CAST_FRAME_BYTES, "Color band fits the decoder");
_Static_assert(TOUCHBAR_CAST_WIRE_MAX <= TOUCHBAR_CAST_PIPE_WINDOW_BYTES, "A full packet fits the transmit window");

static size_t payload_size(touchbar_cast_kind_t kind) {
    switch (kind) {
        case TOUCHBAR_CAST_HELLO:
        case TOUCHBAR_CAST_HELLO_COLOR:
        case TOUCHBAR_CAST_HELLO_FAST:
        case TOUCHBAR_CAST_HELLO_PIPE:
        case TOUCHBAR_CAST_HELLO_WIDE: return 0;
        case TOUCHBAR_CAST_WIDE_PRESENT: return 2;
        case TOUCHBAR_CAST_FRAME: return TOUCHBAR_CAST_FRAME_BYTES;
        case TOUCHBAR_CAST_COLOR_BAND: return TOUCHBAR_CAST_COLOR_PAYLOAD_BYTES;
        default: return SIZE_MAX;
    }
}

static size_t encode(touchbar_cast_kind_t kind, const uint8_t *pixels, size_t payload,
                     uint8_t *wire, size_t capacity) {
    if (!wire || capacity < TOUCHBAR_CAST_WIRE_MAX || payload > TOUCHBAR_CAST_FRAME_BYTES ||
        (payload && !pixels))
        return 0;
    const uint8_t header[] = {'T', 'B', 1, (uint8_t)kind};
    const size_t body_end = sizeof header + payload;
    uint32_t crc = UINT32_MAX;
    size_t code_at = 1, out = 2;
    uint8_t code = 1;
    wire[0] = 0;
    for (size_t i = 0; i < body_end + 4; ++i) {
        uint8_t value;
        if (i < body_end) {
            value = i < sizeof header ? header[i] : pixels[i - sizeof header];
            crc = crc_byte(crc, value);
        } else {
            value = (uint8_t)(~crc >> (8 * (i - body_end)));
        }
        if (value) {
            wire[out++] = value;
            ++code;
        }
        if (!value || code == 255) {
            wire[code_at] = code;
            code_at = out++;
            code = 1;
        }
    }
    wire[code_at] = code;
    wire[out++] = 0;
    return out;
}

size_t touchbar_cast_encode(touchbar_cast_kind_t kind, const uint8_t *pixels,
                            uint8_t *wire, size_t capacity) {
    return encode(kind, pixels, payload_size(kind), wire, capacity);
}

static size_t run_length(const uint8_t *rgb, size_t count) {
    const size_t limit = count < 128 ? count : 128;
    size_t n = 1;
    while (n < limit && rgb[2 * n] == rgb[0] && rgb[2 * n + 1] == rgb[1]) ++n;
    return n;
}

static size_t pack(const uint8_t *rgb565, size_t count, uint8_t *data, size_t capacity) {
    size_t out = 0, i = 0;
    while (i < count) {
        const size_t run = run_length(rgb565 + i * 2, count - i);
        if (run >= 3) {
            if (out + 3 > capacity) return 0;
            data[out++] = (uint8_t)(0x80 | (run - 1));
            data[out++] = rgb565[2 * i];
            data[out++] = rgb565[2 * i + 1];
            i += run;
        } else {
            const size_t start = i++;
            while (i < count && i - start < 128 && run_length(rgb565 + i * 2, count - i) < 3) ++i;
            const size_t pixels = i - start;
            if (out + 1 + 2 * pixels > capacity) return 0;
            data[out++] = (uint8_t)(pixels - 1);
            memcpy(data + out, rgb565 + start * 2, pixels * 2);
            out += pixels * 2;
        }
    }
    return out;
}

static bool valid_rows(uint16_t row, uint8_t rows) {
    return rows && rows <= TOUCHBAR_CAST_PACKED_ROWS && row + rows <= TOUCHBAR_CAST_COLOR_HEIGHT;
}

static bool valid_columns(uint8_t column, uint8_t columns) {
    return columns && (column | columns) % 2 == 0 && column + columns <= TOUCHBAR_CAST_COLOR_WIDTH;
}

size_t touchbar_cast_encode_packed(uint16_t sequence, uint16_t row, uint8_t rows,
                                  const uint8_t *rgb565, uint8_t *wire, size_t capacity) {
    if (!rgb565 || !valid_rows(row, rows)) return 0;
    uint8_t data[TOUCHBAR_CAST_FRAME_BYTES] = {
        (uint8_t)sequence, (uint8_t)(sequence >> 8), (uint8_t)row, (uint8_t)(row >> 8), rows,
    };
    const size_t meta = TOUCHBAR_CAST_PACKED_META;
    const size_t size = pack(rgb565, (size_t)rows * TOUCHBAR_CAST_COLOR_WIDTH, data + meta, sizeof data - meta);
    return size ? encode(TOUCHBAR_CAST_COLOR_PACKED, data, meta + size, wire, capacity) : 0;
}

static bool valid_wide_region(uint16_t row, uint8_t rows, uint16_t column, uint16_t columns) {
    return rows && rows <= TOUCHBAR_CAST_PACKED_ROWS && row + rows <= TOUCHBAR_CAST_WIDE_HEIGHT &&
           columns && ((column | columns) & 1) == 0 && column + columns <= TOUCHBAR_CAST_WIDE_WIDTH;
}

static size_t encode_region(touchbar_cast_kind_t kind, uint16_t sequence, uint16_t row, uint8_t rows,
                            uint16_t column, uint16_t columns, const uint8_t *rgb565,
                            uint8_t *wire, size_t capacity) {
    const bool wide = kind == TOUCHBAR_CAST_WIDE_REGION;
    const size_t width = wide ? TOUCHBAR_CAST_WIDE_WIDTH : TOUCHBAR_CAST_COLOR_WIDTH;
    uint8_t data[TOUCHBAR_CAST_FRAME_BYTES] = {
        (uint8_t)sequence, (uint8_t)(sequence >> 8), (uint8_t)row, (uint8_t)(row >> 8), rows,
    };
    data[5] = (uint8_t)column;
    data[6] = wide ? (uint8_t)(column >> 8) : (uint8_t)columns;
    data[7] = (uint8_t)columns;
    data[8] = (uint8_t)(columns >> 8);
    size_t out = wide ? TOUCHBAR_CAST_WIDE_REGION_META : TOUCHBAR_CAST_REGION_META;
    if (columns == width) {
        const size_t size = pack(rgb565, (size_t)rows * columns, data + out, sizeof data - out);
        if (!size) return 0;
        out += size;
    } else {
        for (size_t y = 0; y < rows; ++y) {
            const uint8_t *start = rgb565 + (y * width + column) * 2;
            const size_t size = pack(start, columns, data + out, sizeof data - out);
            if (!size) return 0;
            out += size;
        }
    }
    return encode(kind, data, out, wire, capacity);
}

size_t touchbar_cast_encode_region(uint16_t sequence, uint16_t row, uint8_t rows,
                                  uint8_t column, uint8_t columns, const uint8_t *rgb565,
                                  uint8_t *wire, size_t capacity) {
    if (!rgb565 || !valid_rows(row, rows) || !valid_columns(column, columns)) return 0;
    return encode_region(TOUCHBAR_CAST_COLOR_REGION, sequence, row, rows, column, columns, rgb565, wire, capacity);
}

size_t touchbar_cast_encode_wide_region(uint16_t sequence, uint16_t row, uint8_t rows,
                                       uint16_t column, uint16_t columns, const uint8_t *rgb565,
                                       uint8_t *wire, size_t capacity) {
    if (!rgb565 || !valid_wide_region(row, rows, column, columns)) return 0;
    return encode_region(TOUCHBAR_CAST_WIDE_REGION, sequence, row, rows, column, columns, rgb565, wire, capacity);
}

static bool dirty_span(const uint8_t *current, const uint8_t *previous, uint8_t rows,
                       unsigned width, uint16_t *column, uint16_t *columns) {
    if (!current || !previous || !rows || !column || !columns) return false;
    const size_t stride = width * 2;
    if (memcmp(current, previous, (size_t)rows * stride) == 0) return false;
    unsigned left = width, right = 0;
    for (unsigned y = 0; y < rows; ++y) {
        if (memcmp(current, previous, stride)) {
            unsigned first = 0, end = width;
            while (first < left && memcmp(current + first * 2, previous + first * 2, 2) == 0) ++first;
            while (end > right && memcmp(current + (end - 1) * 2, previous + (end - 1) * 2, 2) == 0) --end;
            if (first < left) left = first;
            if (end > right) right = end;
        }
        current += stride;
        previous += stride;
    }
    left &= ~1u;
    right = (right + 1) & ~1u;
    *column = (uint16_t)left;
    *columns = (uint16_t)(right - left);
    return true;
}

bool touchbar_cast_dirty_span(const uint8_t *current, const uint8_t *previous,
                              uint8_t rows, uint8_t *column, uint8_t *columns) {
    uint16_t x, count;
    if (!column || !columns || !dirty_span(current, previous, rows, TOUCHBAR_CAST_COLOR_WIDTH, &x, &count))
        return false;
    *column = (uint8_t)x;
    *columns = (uint8_t)count;
    return true;
}

bool touchbar_cast_wide_dirty_span(const uint8_t *current, const uint8_t *previous,
                                   uint8_t rows, uint16_t *column, uint16_t *columns) {
    return dirty_span(current, previous, rows, TOUCHBAR_CAST_WIDE_WIDTH, column, columns);
}

bool touchbar_cast_unpack(const uint8_t *packed, size_t packed_size, uint8_t *rgb565, size_t rgb_size) {
    size_t in = 0, out = 0;
    if (!packed || !rgb565 || !rgb_size || rgb_size % 2 != 0) return false;
    while (in < packed_size) {
        const uint8_t marker = packed[in++];
        const size_t bytes = 2 * ((marker & 0x7f) + 1);
        if (bytes > rgb_size - out) return false;
        if (marker & 0x80) {
            if (packed_size - in < 2) return false;
            const uint8_t high = packed[in++], low = packed[in++];
            for (size_t i = 0; i < bytes; i += 2) {
                rgb565[out++] = high;
                rgb565[out++] = low;
            }
        } else {
            if (packed_size - in < bytes) return false;
            memcpy(rgb565 + out, packed + in, bytes);
            in += bytes;
            out += bytes;
        }
    }
    return out == rgb_size;
}

bool touchbar_cast_feed(touchbar_cast_decoder_t *decoder, uint8_t byte,
                         touchbar_cast_packet_t *packet) {
    if (byte) {
        if (decoder->length < sizeof decoder->bytes) decoder->bytes[decoder->length++] = byte;
        else decoder->overflow = true;
        return false;
    }
    const size_t length = decoder->overflow ? 0 : decoder->length;
    decoder->length = 0;
    decoder->overflow = false;
    if (length == 0) return false;

    uint8_t *bytes = decoder->bytes;
    size_t input = 0, output = 0;
    while (input < length) {
        unsigned code = bytes[input++];
        if (!code || code - 1 > length - input) return false;
        for (unsigned i = 1; i < code; ++i) bytes[output++] = bytes[input++];
        if (code < 255 && input < length) bytes[output++] = 0;
    }

    if (output < 8 || bytes[0] != 'T' || bytes[1] != 'B' || bytes[2] != 1) return false;
    const touchbar_cast_kind_t kind = (touchbar_cast_kind_t)bytes[3];
    const size_t payload = output - 8;
    const bool region = kind == TOUCHBAR_CAST_COLOR_REGION;
    const bool wide = kind == TOUCHBAR_CAST_WIDE_REGION;
    if (kind == TOUCHBAR_CAST_COLOR_PACKED || region || wide) {
        const size_t meta_size = wide ? TOUCHBAR_CAST_WIDE_REGION_META :
            region ? TOUCHBAR_CAST_REGION_META : TOUCHBAR_CAST_PACKED_META;
        if (payload <= meta_size ||
            payload > TOUCHBAR_CAST_FRAME_BYTES) return false;
    } else if (payload != payload_size(kind)) return false;

    uint32_t expected = 0;
    for (unsigned i = 0; i < 4; ++i) expected |= (uint32_t)bytes[output - 4 + i] << (i * 8);
#ifdef ESP_PLATFORM
    if (esp_rom_crc32_le(0, bytes, output - 4) != expected) return false;
#else
    uint32_t crc = UINT32_MAX;
    for (size_t i = 0; i < output - 4; ++i) crc = crc_byte(crc, bytes[i]);
    if (~crc != expected) return false;
#endif
    uint16_t row = 0, sequence = 0;
    uint8_t rows = 0;
    uint16_t column = 0, columns = 0;
    size_t meta = 0;
    if (kind == TOUCHBAR_CAST_WIDE_PRESENT || wide) {
        sequence = (uint16_t)(bytes[4] | (bytes[5] << 8));
        meta = 2;
        if (wide) {
            row = (uint16_t)(bytes[6] | (bytes[7] << 8));
            rows = bytes[8];
            column = (uint16_t)(bytes[9] | (bytes[10] << 8));
            columns = (uint16_t)(bytes[11] | (bytes[12] << 8));
            if (!valid_wide_region(row, rows, column, columns)) return false;
            meta = TOUCHBAR_CAST_WIDE_REGION_META;
        }
    } else if (kind == TOUCHBAR_CAST_COLOR_BAND || kind == TOUCHBAR_CAST_COLOR_PACKED || region) {
        row = (uint16_t)(bytes[6] | (bytes[7] << 8));
        if (row >= TOUCHBAR_CAST_COLOR_HEIGHT) return false;
        sequence = (uint16_t)(bytes[4] | (bytes[5] << 8));
        columns = TOUCHBAR_CAST_COLOR_WIDTH;
        if (kind == TOUCHBAR_CAST_COLOR_PACKED || region) {
            rows = bytes[8];
            if (!valid_rows(row, rows)) return false;
            meta = region ? TOUCHBAR_CAST_REGION_META : TOUCHBAR_CAST_PACKED_META;
            if (region) {
                column = bytes[9];
                columns = bytes[10];
                if (!valid_columns(column, columns)) return false;
            }
        } else {
            if (row % TOUCHBAR_CAST_COLOR_ROWS != 0) return false;
            rows = row + TOUCHBAR_CAST_COLOR_ROWS <= TOUCHBAR_CAST_COLOR_HEIGHT
                ? TOUCHBAR_CAST_COLOR_ROWS : TOUCHBAR_CAST_COLOR_HEIGHT - row;
            meta = TOUCHBAR_CAST_COLOR_BAND_META;
        }
    }
    packet->kind = kind;
    packet->pixels = payload ? bytes + 4 + meta : NULL;
    packet->sequence = sequence;
    packet->row = row;
    packet->rows = rows;
    packet->column = column;
    packet->columns = columns;
    packet->pixel_bytes = payload - meta;
    return true;
}
