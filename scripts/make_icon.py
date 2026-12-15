# Generate a placeholder 1024x1024 app icon (stdlib only).
# The original icon PNGs cannot be pushed through the GitHub connector
# (text files only), so CI generates this stand-in before building.
import struct, zlib, math, os

W = H = 1024
rows = []
for y in range(H):
    t = y / (H - 1)
    # vertical gradient: deep teal -> blue
    r0, g0, b0 = 10, 42, 52
    r1, g1, b1 = 6, 110, 160
    br = int(r0 + (r1 - r0) * t)
    bg = int(g0 + (g1 - g0) * t)
    bb = int(b0 + (b1 - b0) * t)
    row = bytearray()
    for x in range(W):
        r, g, b = br, bg, bb
        # map pin: white circle + triangle tail
        dx, dy = x - 512, y - 420
        d = math.hypot(dx, dy)
        in_circle = d <= 200
        in_tail = 560 <= y <= 830 and abs(x - 512) <= (830 - y) * 0.62
        if in_circle or in_tail:
            r, g, b = 255, 255, 255
        if d <= 88:  # pin hole
            r, g, b = 5, 199, 158
        row += bytes((r, g, b))
    rows.append(b"\x00" + bytes(row))
raw = b"".join(rows)

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(raw, 6))
png += chunk(b"IEND", b"")
out = "KikoMap/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
os.makedirs(os.path.dirname(out), exist_ok=True)
open(out, "wb").write(png)
print("wrote", out, len(png), "bytes")
