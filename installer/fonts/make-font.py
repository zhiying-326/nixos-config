#!/usr/bin/env python3
"""Generate the loom-console PSF2 fonts from Spleen BDFs.

The NixOS live ISO leaves console.font unset, so Linux consoles use the
kernel built-in CP437 font — and every console font shipped by kbd/terminus
was scanned: none contains the rounded box-drawing arcs (U+256D–U+2570) or
✓/✗ that Loom renders. This script selects the glyphs Loom needs from
Spleen (BSD-2-Clause, see LICENSE next to this script) and emits PSF2
fonts with a unicode map; install.sh / loom load them via setfont on TTYs.

Two sizes are generated:
  loom-console.psfu        8x16,  for framebuffers < 1200px tall
  loom-console-16x32.psfu  16x32, for HiDPI framebuffers (>= 1200px tall)
The 16x32 variant is a NATIVE Spleen size (smooth arcs), not a pixel-doubled
8x16: `setfont -d` doubling is avoided entirely.

The Spleen BDFs lack U+25B6/U+2717. U+2717's bitmap is extracted from the
8x16 PSF's unicode alias (PSF1 or PSF2 both accepted) and pixel-scaled to
the target size; U+25B6's upstream alias is actually the thin → glyph
(wrong shape), so a filled ▶ triangle is synthesized instead.

Regenerate (both sizes):
  out=$(nix build nixpkgs#spleen --no-link --print-out-paths)
  python3 installer/fonts/make-font.py \
    "$out/share/fonts/misc/spleen-8x16.bdf" "$out/share/consolefonts/spleen-8x16.psfu"
  python3 installer/fonts/make-font.py \
    "$out/share/fonts/misc/spleen-16x32.bdf" "$out/share/consolefonts/spleen-8x16.psfu"

Only stdlib is used. The outputs are committed (installer/fonts/) so the
live installer never needs to build fonts at install time.
"""

import os
import struct
import sys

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
    font_bbx = (8, 16, 0, 0)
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
    """Extract glyph bitmaps for cps from a PSF1/PSF2 font's unicode table.

    Returns {cp: (width, height, bitmap)} at the SOURCE font's size.
    """
    d = open(path, "rb").read()
    found = {}
    if d[:2] == b"\x36\x04":
        mode, cs = d[2], d[3]
        n = 512 if mode & 1 else 256
        i = 4 + n * cs
        idx = 0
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
                    found[cp] = (8, cs, d[4 + idx * cs : 4 + (idx + 1) * cs])
            idx += 1
    elif d[:4] == b"\x72\xb5\x4a\x86":
        _, _ver, hs, flags, n, cs, h, w = struct.unpack_from("<8I", d, 0)
        if not flags & 1:
            raise SystemExit(f"{path}: PSF2 without a unicode map")
        i = hs + n * cs
        for idx in range(n):
            cur = bytearray()
            seqs = []
            while i < len(d):
                b = d[i]
                i += 1
                if b == 0xFF:
                    break
                if b == 0xFE:
                    seqs.append(bytes(cur))
                    cur = bytearray()
                else:
                    cur.append(b)
            seqs.append(bytes(cur))
            for s in seqs:
                try:
                    cp = ord(s.decode("utf-8"))
                except (UnicodeDecodeError, TypeError):
                    continue
                if cp in cps and cp not in found:
                    found[cp] = (w, h, d[hs + idx * cs : hs + (idx + 1) * cs])
    else:
        raise SystemExit(f"{path}: expected a PSF1/PSF2 font")
    missing = [cp for cp in cps if cp not in found]
    if missing:
        raise SystemExit(f"PSF lacks alias glyphs: {[hex(c) for c in missing]}")
    return found


def scale_bitmap(bitmap, sw, sh, dw, dh):
    """Nearest-neighbor pixel replication by integer factors."""
    if (sw, sh) == (dw, dh):
        return bitmap
    if dw % sw or dh % sh:
        raise SystemExit(f"non-integer font scaling {sw}x{sh} -> {dw}x{dh}")
    fx, fy = dw // sw, dh // sh
    sb, db = (sw + 7) // 8, (dw + 7) // 8
    out = bytearray()
    for y in range(sh):
        row = 0
        for x in range(sw):
            if bitmap[y * sb + x // 8] & (0x80 >> (x % 8)):
                for dx in range(fx):
                    row |= 1 << (dw - 1 - (x * fx + dx))
        out += row.to_bytes(db, "big") * fy
    return bytes(out)


# Filled right-pointing triangle (U+25B6), 8x16, vertically centered.
# Spleen's PSF "alias" for U+25B6 is the thin → glyph; synthesize the real
# shape and pixel-scale it to the target size.
TRIANGLE_8x16 = bytes([
    0x00, 0x00, 0x00, 0x00,
    0x80, 0xE0, 0xF8, 0xFE, 0xFE, 0xF8, 0xE0, 0x80,
    0x00, 0x00, 0x00, 0x00,
])


def cell_bitmap(bbx, rows, font_bbx, width, height):
    """Place a BDF glyph bitmap into a full width x height cell."""
    w, h, xoff, yoff = bbx
    if w > width or h > height:
        raise SystemExit(f"glyph larger than cell: {bbx}")
    cell = [[0] * width for _ in range(height)]
    # Cell row 0 is the top of the font bounding box.
    top_y = font_bbx[3] + font_bbx[1] - 1
    for r, row in enumerate(rows):
        y = yoff + h - 1 - r
        cy = top_y - y
        if not 0 <= cy < height:
            continue
        for x in range(w):
            bit = (row[x // 8] >> (7 - x % 8)) & 1
            cx = xoff + x
            if 0 <= cx < width:
                cell[cy][cx] = bit
    bytewidth = (width + 7) // 8
    out = bytearray()
    for row in cell:
        v = 0
        for x, bit in enumerate(row):
            v |= bit << (width - 1 - x)
        out += v.to_bytes(bytewidth, "big")
    return bytes(out)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    glyphs, font_bbx = parse_bdf(sys.argv[1])
    width, height = font_bbx[0], font_bbx[1]
    if (width, height) not in ((8, 16), (16, 32)):
        raise SystemExit(f"unsupported BDF size {width}x{height}")
    # ✗: not in the BDFs; take the PSF alias bitmap (any size) and scale it.
    # ▶: synthesized.
    extra = {
        cp: scale_bitmap(b, sw, sh, width, height)
        for cp, (sw, sh, b) in psf_aliases(sys.argv[2], [0x2717]).items()
    }
    extra[0x25B6] = scale_bitmap(TRIANGLE_8x16, 8, 16, width, height)
    missing = [cp for cp in CORE if cp not in glyphs and cp not in extra]
    if missing:
        raise SystemExit(f"BDF lacks core glyphs: {[hex(c) for c in missing]}")
    bitmaps = {
        cp: cell_bitmap(*glyphs[cp], font_bbx, width, height) for cp in glyphs
    }
    bitmaps.update(extra)
    # ASCII stays at its native slot: the kernel requires slot 32 (space) to
    # be blank (it fills the background with it); 0–31 get blank glyphs.
    blank = bytes(height * ((width + 7) // 8))
    selected = list(range(128))
    for cp in selected:
        bitmaps.setdefault(cp, blank)
    selected += [cp for cp in CORE if cp >= 128 and cp in bitmaps]
    selected += [cp for cp in OPTIONAL if cp in glyphs and cp not in selected]
    if len(selected) > 512:
        raise SystemExit("more than 512 glyphs; kernel console limit")
    # The kernel KDFONTOP only accepts 256/512 glyphs. kbd rounds up for
    # width-8 fonts but NOT wider ones: a 301-glyph 16x32 font fails with
    # EINVAL on kernel 7.x (seen on real hardware). Pad with blank glyphs
    # (no unicode entries) so the file loads everywhere as-is.
    target = 256 if len(selected) <= 256 else 512
    pad = target - len(selected)

    name = (
        "loom-console.psfu"
        if (width, height) == (8, 16)
        else f"loom-console-{width}x{height}.psfu"
    )
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), name)
    charsize = height * ((width + 7) // 8)
    with open(out, "wb") as f:
        f.write(struct.pack("<4sIIIIIII", b"\x72\xb5\x4a\x86", 0, 32, 1,
                            target, charsize, height, width))
        for cp in selected:
            f.write(bitmaps[cp])
        f.write(bytes(charsize * pad))
        for cp in selected:
            if cp >= 32:
                f.write(chr(cp).encode("utf-8") + b"\xff")
            else:
                f.write(b"\xff")
        f.write(b"\xff" * pad)
    print(f"wrote {out}: {target} glyphs ({len(selected)} used), {width}x{height}, PSF2+unicode")


if __name__ == "__main__":
    main()
