#include "touchbar_cast.h"

static uint32_t crc_byte(uint32_t crc, uint8_t byte) {
    crc ^= byte;
    for (unsigned bit = 0; bit < 8; ++bit)
        crc = (crc >> 1) ^ (crc & 1 ? 0xedb88320u : 0);
    return crc;
}

_Static_assert(TOUCHBAR_CAST_COLOR_PAYLOAD_BYTES <= TOUCHBAR_CAST_FRAME_BYTES, "Color band fits the decoder");

static size_t payload_size(touchbar_cast_kind_t kind) {
    switch (kind) {
        case TOUCHBAR_CAST_HELLO:
        case TOUCHBAR_CAST_HELLO_COLOR:
        case TOUCHBAR_CAST_HELLO_FAST: return 0;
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

size_t touchbar_cast_encode_packed(uint16_t sequence, uint16_t row, uint8_t rows,
                                  const uint8_t *rgb565, uint8_t *wire, size_t capacity) {
    if (!rgb565 || !rows || rows > TOUCHBAR_CAST_PACKED_ROWS || row + rows > TOUCHBAR_CAST_COLOR_HEIGHT)
        return 0;
    uint8_t data[TOUCHBAR_CAST_FRAME_BYTES] = {
        (uint8_t)sequence, (uint8_t)(sequence >> 8), (uint8_t)row, (uint8_t)(row >> 8), rows,
    };
    size_t out = TOUCHBAR_CAST_PACKED_META, i = 0;
    const size_t count = (size_t)rows * TOUCHBAR_CAST_COLOR_WIDTH;
    while (i < count) {
        const size_t run = run_length(rgb565 + i * 2, count - i);
        if (run >= 3) {
            if (out + 3 > sizeof data) return 0;
            data[out++] = (uint8_t)(0x80 | (run - 1));
            data[out++] = rgb565[2 * i];
            data[out++] = rgb565[2 * i + 1];
            i += run;
        } else {
            const size_t start = i++;
            while (i < count && i - start < 128 && run_length(rgb565 + i * 2, count - i) < 3) ++i;
            const size_t pixels = i - start;
            if (out + 1 + 2 * pixels > sizeof data) return 0;
            data[out++] = (uint8_t)(pixels - 1);
            for (size_t j = start * 2; j < i * 2; ++j) data[out++] = rgb565[j];
        }
    }
    return encode(TOUCHBAR_CAST_COLOR_PACKED, data, out, wire, capacity);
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
            for (size_t i = 0; i < bytes; ++i) rgb565[out++] = packed[in++];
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
    if (kind == TOUCHBAR_CAST_COLOR_PACKED) {
        if (payload <= TOUCHBAR_CAST_PACKED_META || payload > TOUCHBAR_CAST_FRAME_BYTES) return false;
    } else if (payload != payload_size(kind)) return false;

    uint32_t crc = UINT32_MAX, expected = 0;
    for (size_t i = 0; i < output - 4; ++i) crc = crc_byte(crc, bytes[i]);
    for (unsigned i = 0; i < 4; ++i) expected |= (uint32_t)bytes[output - 4 + i] << (i * 8);
    if (~crc != expected) return false;
    uint16_t row = 0, sequence = 0;
    uint8_t rows = 0;
    size_t meta = 0;
    if (kind == TOUCHBAR_CAST_COLOR_BAND || kind == TOUCHBAR_CAST_COLOR_PACKED) {
        row = (uint16_t)(bytes[6] | (bytes[7] << 8));
        if (row >= TOUCHBAR_CAST_COLOR_HEIGHT) return false;
        sequence = (uint16_t)(bytes[4] | (bytes[5] << 8));
        if (kind == TOUCHBAR_CAST_COLOR_PACKED) {
            rows = bytes[8];
            if (!rows || rows > TOUCHBAR_CAST_PACKED_ROWS || row + rows > TOUCHBAR_CAST_COLOR_HEIGHT)
                return false;
            meta = TOUCHBAR_CAST_PACKED_META;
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
    packet->pixel_bytes = payload - meta;
    return true;
}
