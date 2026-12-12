#!/usr/bin/env python3
"""Mean luminance of a PNG, to prove FLAG_SECURE blanks the captured window."""

import struct
import sys
import zlib


def mean_luma(path):
    data = open(path, 'rb').read()
    assert data[:8] == b'\x89PNG\r\n\x1a\n', 'not a PNG'
    pos = 8
    width = height = depth = color = None
    idat = bytearray()
    while pos < len(data):
        length, kind = struct.unpack('>I4s', data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b'IHDR':
            width, height, depth, color = struct.unpack('>IIBB', body[:10])
            interlace = body[12]
            assert depth == 8 and interlace == 0, 'unsupported PNG layout'
        elif kind == b'IDAT':
            idat += body
        elif kind == b'IEND':
            break
    channels = {0: 1, 2: 3, 4: 2, 6: 4}[color]
    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    previous = bytearray(stride)
    total = 0
    rows = 0
    offset = 0
    for _ in range(height):
        filter_type = raw[offset]
        offset += 1
        line = bytearray(raw[offset:offset + stride])
        offset += stride
        for i in range(stride):
            left = line[i - channels] if i >= channels else 0
            up = previous[i]
            upper_left = previous[i - channels] if i >= channels else 0
            if filter_type == 1:
                line[i] = (line[i] + left) & 0xFF
            elif filter_type == 2:
                line[i] = (line[i] + up) & 0xFF
            elif filter_type == 3:
                line[i] = (line[i] + ((left + up) >> 1)) & 0xFF
            elif filter_type == 4:
                p = left + up - upper_left
                pa, pb, pc = abs(p - left), abs(p - up), abs(p - upper_left)
                predictor = left if pa <= pb and pa <= pc else (up if pb <= pc else upper_left)
                line[i] = (line[i] + predictor) & 0xFF
        previous = line
        if channels >= 3:
            for i in range(0, stride, channels):
                total += line[i] + line[i + 1] + line[i + 2]
            rows += width * 3
        else:
            for i in range(0, stride, channels):
                total += line[i]
            rows += width
    return total / max(rows, 1)


if __name__ == '__main__':
    path = sys.argv[1]
    value = mean_luma(path)
    print(f'{path} mean_luma={value:.1f}')
    if '--max' in sys.argv:
        limit = float(sys.argv[sys.argv.index('--max') + 1])
        sys.exit(0 if value <= limit else 1)
    if '--min' in sys.argv:
        limit = float(sys.argv[sys.argv.index('--min') + 1])
        sys.exit(0 if value >= limit else 1)
