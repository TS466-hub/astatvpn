#!/usr/bin/env python3
"""Рисует монохромную букву A на орбите и генерирует значки для всех платформ.

Запуск из apps/client: python3 tool/make_icons.py. Сторонние библиотеки не нужны.
"""
import math
import os
import struct
import zlib

BLACK, WHITE, CLEAR = 0, 246, (0, 0)


def coverage(distance, size):
    """Сглаживает границу фигуры на ширину одного пикселя."""
    return min(1, max(0, 0.5 - distance * size))


def segment_distance(x, y, start, end):
    dx, dy = end[0] - start[0], end[1] - start[1]
    length_squared = dx * dx + dy * dy
    if length_squared == 0:
        return math.hypot(x - start[0], y - start[1])
    t = min(1, max(0, ((x - start[0]) * dx + (y - start[1]) * dy) / length_squared))
    return math.hypot(x - start[0] - t * dx, y - start[1] - t * dy)


def render(size, glyph_height, background=(BLACK, 255), plate=None, radius=0.0):
    """Плашка с прозрачными полями используется в macOS и Windows."""
    # Координаты макета №4. Масштаб одинаков для буквы и орбиты.
    scale = glyph_height / 170

    def point(x, y):
        return (0.5 + (x - 126) * scale, 0.5 + (y - 129) * scale)

    def cubic(points):
        result = []
        for index in range(25):
            t = index / 24
            u = 1 - t
            weights = (u**3, 3*u*u*t, 3*u*t*t, t**3)
            result.append(point(*(sum(weight * p[axis] for weight, p in zip(weights, points)) for axis in (0, 1))))
        return list(zip(result, result[1:]))

    letter = [(point(92, 171), point(128, 87)), (point(128, 87), point(164, 171)),
              (point(106, 143), point(150, 143))]
    orbit = (
        cubic([(65, 153), (35, 132), (83, 80), (145, 74)])
        + cubic([(145, 74), (172, 71), (192, 78), (197, 90)])
        + cubic([(191, 127), (178, 160), (126, 193), (80, 183)])
    )
    # Отбрасываем отрезки вдали от пикселя до вычисления расстояния.
    shapes = [(a, b, width * scale / 2) for segments, width in ((letter, 12), (orbit, 10)) for a, b in segments]
    shapes += [(point(x, y), point(x, y), 9 * scale) for x, y in ((197, 90), (80, 183))]
    margin = 0.5 / size
    edges = [(a, b, r, min(a[0], b[0])-r-margin, max(a[0], b[0])+r+margin,
              min(a[1], b[1])-r-margin, max(a[1], b[1])+r+margin) for a, b, r in shapes]

    rows = []
    for py in range(size):
        row = bytearray()
        y = (py + 0.5) / size
        active = [(a, b, r, lo, hi) for a, b, r, lo, hi, top, bottom in edges if top <= y <= bottom]
        for px in range(size):
            x = (px + 0.5) / size
            shade, alpha = background
            if plate is not None:
                qx = abs(x - 0.5) - plate / 2 + radius
                qy = abs(y - 0.5) - plate / 2 + radius
                distance = math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - radius
                alpha = round(255 * coverage(distance, size))
            distance = min((segment_distance(x, y, a, b) - r for a, b, r, lo, hi in active if lo <= x <= hi), default=1)
            ink = coverage(distance, size)
            if ink > 0:
                opacity = ink + alpha / 255 * (1 - ink)
                shade = round((WHITE * ink + shade * alpha / 255 * (1 - ink)) / opacity)
                alpha = round(255 * opacity)
            row.extend((shade, shade, shade, alpha))
        rows.append(bytes(row))
    return rows


def png(rows, alpha=True):
    size = len(rows)
    raw = bytearray()
    for row in rows:
        raw.append(0)
        raw += row if alpha else b"".join(row[i:i + 3] for i in range(0, len(row), 4))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    header = struct.pack(">IIBBBBB", size, size, 8, 6 if alpha else 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


def ico(sizes):
    images = [png(render(s, 0.60, plate=0.94, radius=0.175)) for s in sizes]
    out = struct.pack("<HHH", 0, 1, len(sizes))
    offset = 6 + 16 * len(sizes)
    for s, data in zip(sizes, images):
        out += struct.pack("<BBBBHHII", s % 256, s % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    return out + b"".join(images)


def main():
    def full(size):
        return png(render(size, 0.55), alpha=False)

    write("assets/icon/icon-1024.png", full(1024))
    # Android: обычный значок и слой для адаптивного (система обрезает края, буква меньше)
    for name, scale in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
        base = f"android/app/src/main/res/mipmap-{name}"
        write(f"{base}/ic_launcher.png", full(int(48 * scale)))
        write(f"{base}/ic_launcher_foreground.png", png(render(int(108 * scale), 0.34, background=CLEAR)))
    write("assets/icon/foreground-432.png", png(render(432, 0.34, background=CLEAR)))
    # iOS: без прозрачности, углы скругляет система
    ios = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for name in os.listdir(ios):
        if name.endswith(".png"):
            points, scale = name[len("Icon-App-"):-len(".png")].split("@")
            write(f"{ios}/{name}", full(round(float(points.split("x")[0]) * int(scale[0]))))
    # macOS: фон на всю площадь, скругление применяет система
    for s in (16, 32, 64, 128, 256, 512, 1024):
        write(f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{s}.png", png(render(s, 0.54, background=(24, 255)), alpha=False))
    write("windows/runner/resources/app_icon.ico", ico([16, 24, 32, 48, 64, 256]))
    print("Значки обновлены")


if __name__ == "__main__":
    main()
