#!/usr/bin/env python3
"""Значки состояния для трея macOS и Windows: буква A на орбите (как значок приложения) и точка состояния.

off — серый знак; connecting — серый знак и зелёное кольцо; on — зелёный знак и зелёная точка.
Серый читается и на светлой, и на тёмной панели. Запуск из apps/client: PYTHONPATH=tool python3 tool/make_tray_icons.py
"""
import math
import struct

from make_icons import CLEAR, coverage, png, render, write

GREY = (142, 142, 147)
GREEN = (34, 197, 94)


def tray(size, state):
    glyph = render(size, 0.74, background=CLEAR)
    color = GREEN if state == "on" else GREY
    rows = []
    cx = cy = 0.80  # точка в правом нижнем углу
    radius = 0.17
    for py, source in enumerate(glyph):
        row = bytearray()
        y = (py + 0.5) / size
        for px in range(size):
            x = (px + 0.5) / size
            ink = source[px * 4 + 3] / 255
            d = math.hypot(x - cx, y - cy)
            # вокруг точки знак вырезан, чтобы точка читалась отдельно
            if state != "off":
                ink *= 1 - coverage(d - radius - 0.07, size)
                if state == "on":
                    dot = coverage(d - radius, size)
                else:
                    dot = min(coverage(d - radius, size), coverage(radius - 0.075 - d, size))
            else:
                dot = 0
            if dot > 0:
                alpha = dot + ink * (1 - dot)
                rgb = [round((GREEN[i] * dot + color[i] * ink * (1 - dot)) / alpha) for i in range(3)]
            else:
                alpha, rgb = ink, list(color)
            row.extend((*rgb, round(255 * alpha)))
        rows.append(bytes(row))
    return png(rows)


def ico(state, sizes=(16, 20, 24, 32, 40, 48, 64)):
    images = [tray(s, state) for s in sizes]
    out = struct.pack("<HHH", 0, 1, len(sizes))
    offset = 6 + 16 * len(sizes)
    for s, data in zip(sizes, images):
        out += struct.pack("<BBBBHHII", s, s, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    return out + b"".join(images)


def main():
    for state in ("off", "connecting", "on"):
        write(f"assets/tray/{state}.png", tray(64, state))
        write(f"assets/tray/{state}.ico", ico(state))
    print("Значки трея обновлены")


if __name__ == "__main__":
    main()
