#!/usr/bin/env python3
"""Generate loom-console.psfu from the Spleen 8x16 BDF.

The NixOS live ISO leaves console.font unset, so Linux consoles use the
kernel built-in CP437 font — and every console font shipped by kbd/terminus
was scanned: none contains the rounded box-drawing arcs (U+256D–U+2570) or
✓/✗ that Loom renders. This script selects the glyphs Loom needs from
Spleen (BSD-2-Clause, see LICENSE next to this script) and emits a PSF2
font with a unicode map; install.sh loads it via setfont on TTYs (Loom frontend).

The Spleen BDF lacks U+25B6/U+2717. U+2717's bitmap is extracted from
upstream's own PSF alias; U+25B6's upstream alias is actually the thin →
glyph (wrong shape), so a filled ▶ triangle is synthesized instead.

Regenerate:
  out=$(nix build nixpkgs#spleen --no-link --print-out-paths)
  python3 installer/fonts/make-font.py \
    "$out/share/fonts/misc/spleen-8x16.bdf" "$out/share/consolefonts/spleen-8x16.psfu"

Only stdlib is used. The output is committed (installer/fonts/loom-console.psfu)
so the live installer never needs to build fonts at install time.
"""

import os
import struct
import sys

WIDTH, HEIGHT = 8, 16

# Exact non-ASCII glyph set Loom renders (src/*.rs plus ratatui's Rounded
# border set). Missing any of these is a hard error.
CORE = [
    *range(0x20, 0x7F),  # printable ASCII
    0xB7, 0xD7,          # · ×
    0x2013, 0x2014, 0x2026,  # – — …
    0x2190, 0x2191, 0x2192, 0x2193,  # ← ↑ → ↓
    0x2500, 0x2502,      # ─ │
    0x256D, 0x256E, 0x256F, 0x2570,  # ╭ ╮ ╯ ╰
    0x2588, 0x2591,      # █ ░
    0x25B6, 0x25CB,      # ▶ ○
    0x2713, 0x2717,      # ✓ ✗
]
# Included when present in the BDF: the rest of box drawing + block elements,
# so future border/gauge tweaks stay covered without regenerating.
OPTIONAL = [cp for cp in range(0x2500, 0x25A0) if cp not in CORE]


def parse_bdf(path):
    glyphs = {}
    font_bbx = (WIDTH, HEIGHT, 0, 0)
    cp = None
    bbx = None
    rows = None
    with open(path, encoding="utf-8") as f:
        for line in f:
            tok = line.split()
            if not tok:
                continue
            if tok[0] == "FONTBOUNDINGBOX":
                font_bbx = tuple(int(x) for x in tok[1:5])
            elif tok[0] == "ENCODING":
                cp = int(tok[1])
            elif tok[0] == "BBX":
                bbx = tuple(int(x) for x in tok[1:5])
            elif tok[0] == "BITMAP":
                rows = []
            elif tok[0] == "ENDCHAR":
                if cp is not None and rows is not None:
                    glyphs[cp] = (bbx, rows)
                cp, bbx, rows = None, None, None
            elif rows is not None:
                rows.append(bytes.fromhex(tok[0]))
    return glyphs, font_bbx


def psf_aliases(path, cps):
    """Extract glyph bitmaps for cps from a PSF1 font's unicode table."""
    d = open(path, "rb").read()
    if d[:2] != b"\x36\x04":
        raise SystemExit(f"{path}: expected PSF1")
    mode, cs = d[2], d[3]
    n = 512 if mode & 1 else 256
    i = 4 + n * cs
    idx = 0
    found = {}
    while i + 1 < len(d):
        seq = []
        while i + 1 < len(d):
            v = struct.unpack_from("<H", d, i)[0]
            i += 2
            if v == 0xFFFF:
                break
            if v != 0xFFFE:
                seq.append(v)
        if not seq:
            break
        for cp in seq:
            if cp in cps and cp not in found:
                found[cp] = d[4 + idx * cs : 4 + (idx + 1) * cs]
        idx += 1
    missing = [cp for cp in cps if cp not in found]
    if missing:
        raise SystemExit(f"PSF lacks alias glyphs: {[hex(c) for c in missing]}")
    return found


# Filled right-pointing triangle (U+25B6), 8x16, vertically centered.
# Spleen's PSF "alias" for U+25B6 is the thin → glyph; synthesize the real shape.
TRIANGLE_25B6 = bytes([
    0x00, 0x00, 0x00, 0x00,
    0x80, 0xE0, 0xF8, 0xFE, 0xFE, 0xF8, 0xE0, 0x80,
    0x00, 0x00, 0x00, 0x00,
])


def cell_bitmap(bbx, rows, font_bbx):
    """Place a BDF glyph bitmap into a full WIDTHxHEIGHT cell."""
    w, h, xoff, yoff = bbx
    if w > WIDTH or h > HEIGHT:
        raise SystemExit(f"glyph larger than cell: {bbx}")
    cell = [[0] * WIDTH for _ in range(HEIGHT)]
    # Cell row 0 is the top of the font bounding box.
    top_y = font_bbx[3] + font_bbx[1] - 1
    for r, row in enumerate(rows):
        y = yoff + h - 1 - r
        cy = top_y - y
        if not 0 <= cy < HEIGHT:
            continue
        for x in range(w):
            bit = (row[x // 8] >> (7 - x % 8)) & 1
            cx = xoff + x
            if 0 <= cx < WIDTH:
                cell[cy][cx] = bit
    return bytes(sum(bit << (7 - x) for x, bit in enumerate(row)) for row in cell)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    glyphs, font_bbx = parse_bdf(sys.argv[1])
    # ✗: not in the BDF; take upstream's PSF alias bitmap. ▶: synthesized.
    extra = psf_aliases(sys.argv[2], [0x2717])
    extra[0x25B6] = TRIANGLE_25B6
    missing = [cp for cp in CORE if cp not in glyphs and cp not in extra]
    if missing:
        raise SystemExit(f"BDF lacks core glyphs: {[hex(c) for c in missing]}")
    bitmaps = {cp: cell_bitmap(*glyphs[cp], font_bbx) for cp in glyphs}
    bitmaps.update(extra)
    # ASCII stays at its native slot: the kernel requires slot 32 (space) to
    # be blank (it fills the background with it); 0–31 get blank glyphs.
    blank = bytes(HEIGHT)
    selected = list(range(128))
    for cp in selected:
        bitmaps.setdefault(cp, blank)
    selected += [cp for cp in CORE if cp >= 128 and cp in bitmaps]
    selected += [cp for cp in OPTIONAL if cp in glyphs and cp not in selected]
    if len(selected) > 512:
        raise SystemExit("more than 512 glyphs; kernel console limit")

    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "loom-console.psfu")
    with open(out, "wb") as f:
        f.write(struct.pack("<4sIIIIIII", b"\x72\xb5\x4a\x86", 0, 32, 1,
                            len(selected), HEIGHT, HEIGHT, WIDTH))
        for cp in selected:
            f.write(bitmaps[cp])
        for cp in selected:
            if cp >= 32:
                f.write(chr(cp).encode("utf-8") + b"\xff")
            else:
                f.write(b"\xff")
    print(f"wrote {out}: {len(selected)} glyphs, {WIDTH}x{HEIGHT}, PSF2+unicode")


if __name__ == "__main__":
    main()
