#!/usr/bin/env python3
"""纯标准库生成 1024x1024 App 图标（无第三方依赖）。"""
import struct, zlib, sys

S = 1024
CX, CY, R = 512, 590, 250
TIP_Y, BASE_Y, HALF = 120, 520, 210
out = sys.argv[1] if len(sys.argv) > 1 else "Resources/Assets.xcassets/AppIcon.appiconset/icon.png"

raw = bytearray()
for y in range(S):
    raw.append(0)
    if TIP_Y <= y < BASE_Y:
        hw = int((y - TIP_Y) / (BASE_Y - TIP_Y) * HALF)
    else:
        hw = 0
    for x in range(S):
        t = (x + y) / (2.0 * S)
        r = int(4 + 12 * t); g = int(58 + 92 * t); b = int(110 + 80 * t)
        dx, dy = x - CX, y - CY
        if dx * dx + dy * dy <= R * R or abs(x - CX) <= hw:
            r, g, b = 235, 248, 255
        raw += bytes((r, g, b))

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", S, S, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
png += chunk(b"IEND", b"")
open(out, "wb").write(png)
print("icon ->", out, len(png), "bytes")
