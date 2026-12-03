#!/usr/bin/env python3
"""A starter for a project's logo kit (name-and-brand skill, logo stage).

Copy it into the project as branding/build.py, then edit the marked parts:
the ICONS, the letters your wordmark needs, and OPTIONS (name, palette, which
icon, which letters). Run:

    python3 branding/build.py            # writes into the folder it lives in

Per option it writes: icon.svg / icon-color.svg, wordmark.svg /
wordmark-color.svg, and preview.png (a sheet: big icon, 64/32/24/16 px, the
wordmark on dark and light, the palette, the icon on a mock bar, the
one-color icon in several theme colors). It also prints a contrast report:
text on the background (wants 4.5:1) and the accent on dark and on white
(wants about 3:1 for a mark).

When Cody picks, mark that option "picked": True. That option then also gets
lockup-light.svg, lockup-dark.svg and tile.svg, and the repo's icon.svg one
folder up. As shipped nothing is picked, so a first run only writes inside
its own folder.

As shipped it rebuilds Transom's three options (Crossbar, Fanlight, T-bar).
Run it in a scratch folder to see the output, then replace them with yours.

Options can set:
- "descender": True     room below the baseline for g, j, p, q, y
- "lockup_scale"        the wordmark's size beside the mark (default 64/86,
                        right for a square mark and an underlined wordmark)
- "lockup_dy"           its vertical offset (default 2)
- "accent_on_light"     a deeper accent for the light lockup, when the
                        accent fades on white

Letters are drawn as paths (no font needed): monoline lowercase on a 40-unit
x-height (baseline y=60) and capitals, covering
a c e g h i l m n o p r s t u w y and A C E G H I L M N O P R S T U W Y.
Add the letters your name needs in the same style: each returns (path data,
advance width) for a letter starting at x. Look at every preview before
showing it: overlaps, clipped descenders and misreadings only show up
rendered.
"""
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent  # the output folder: branding/

# ------------------------------------------------------------------ letters (EDIT: add yours)
# Monoline lowercase on a 40-unit x-height (baseline y=60, x-height y=20).
# Each returns (path data, advance width) for a letter starting at x.

def t(x):
    return (f"M{x+10} 6 V48 A12 12 0 0 0 {x+22} 60 M{x} 22 H{x+23}", 26)

def r(x):
    return (f"M{x} 22 V60 M{x} 38 A18 18 0 0 1 {x+18} 20 H{x+22}", 26)

def a(x):
    return (f"M{x+40} 40 A20 20 0 1 0 {x} 40 A20 20 0 1 0 {x+40} 40 Z M{x+40} 22 V60", 44)

def n(x):
    return (f"M{x} 22 V60 M{x} 38 A16 16 0 0 1 {x+32} 38 V60", 36)

def s(x):
    return (f"M{x+27} 25 C{x+24} 21 {x+19} 20 {x+14} 20 C{x+7} 20 {x+2} 24 {x+2} 30 "
            f"C{x+2} 36 {x+9} 38 {x+15} 40 C{x+21} 42 {x+28} 44 {x+28} 51 "
            f"C{x+28} 57 {x+22} 60 {x+14} 60 C{x+8} 60 {x+3} 58 {x+1} 54", 32)

def o(x):
    return (f"M{x+40} 40 A20 20 0 1 0 {x} 40 A20 20 0 1 0 {x+40} 40 Z", 44)

def o_window(x):
    # A rounded square with a mullion and transom: a window for an "o".
    return (f"M{x+6} 20 H{x+34} A6 6 0 0 1 {x+40} 26 V54 A6 6 0 0 1 {x+34} 60 H{x+6} "
            f"A6 6 0 0 1 {x} 54 V26 A6 6 0 0 1 {x+6} 20 Z M{x} 49 H{x+40}", 44)

def m(x):
    return (f"M{x} 22 V60 M{x} 36 A13 13 0 0 1 {x+26} 36 V60 M{x+26} 36 A13 13 0 0 1 {x+52} 36 V60", 52)

def word(letters, x=8, gap=10):
    parts = []
    for letter in letters:
        d, w = letter(x)
        parts.append(d)
        x += w + gap
    return " ".join(parts), x - gap

# Monoline capitals on a 40-unit cap height (y=20..60), for option 2.
def T(x):  return (f"M{x} 20 H{x+30} M{x+15} 20 V60", 30)
def R(x):  return (f"M{x} 60 V20 H{x+16} A10 10 0 0 1 {x+16} 40 H{x} M{x+14} 40 L{x+28} 60", 28)
def A(x):  return (f"M{x} 60 L{x+16} 20 L{x+32} 60 M{x+6} 46 H{x+26}", 32)
def N(x):  return (f"M{x} 60 V20 L{x+28} 60 V20", 28)
def S(x):  return (f"M{x+26} 26 C{x+23} 21 {x+18} 20 {x+13} 20 C{x+6} 20 {x+1} 24 {x+1} 30 "
                   f"C{x+1} 37 {x+8} 38 {x+14} 40 C{x+20} 42 {x+27} 44 {x+27} 51 "
                   f"C{x+27} 57 {x+21} 60 {x+13} 60 C{x+7} 60 {x+2} 58 {x} 54", 28)
def O(x):  return (f"M{x+40} 40 A20 20 0 1 0 {x} 40 A20 20 0 1 0 {x+40} 40 Z", 40)
def M(x):  return (f"M{x} 60 V20 L{x+18} 46 L{x+36} 20 V60", 36)

# Added for Locus and Rayleigh, in the same monoline style. Descenders (y, g)
# reach y=78, so options using them set "descender": True for a taller box.
def l(x):
    return (f"M{x} 4 V48 A12 12 0 0 0 {x+12} 60", 14)

def c(x):
    return (f"M{x+34.1} 25.9 A20 20 0 1 0 {x+34.1} 54.1", 38)

def u(x):
    return (f"M{x} 22 V42 A16 16 0 0 0 {x+32} 42 M{x+32} 22 V60", 36)

def y(x):
    return (f"M{x} 22 V40 A16 16 0 0 0 {x+32} 40 M{x+32} 22 V64 A14 14 0 0 1 {x+18} 78 H{x+8}", 36)

def e(x):
    return (f"M{x+1} 40 H{x+40} A20 20 0 1 0 {x+34.1} 54.1", 44)

def i(x):
    return (f"M{x+2} 22 V60 M{x+2} 7 V8", 4)

def g(x):
    return (f"M{x+40} 40 A20 20 0 1 0 {x} 40 A20 20 0 1 0 {x+40} 40 Z "
            f"M{x+40} 22 V64 A14 14 0 0 1 {x+26} 78 H{x+10}", 44)

def h(x):
    return (f"M{x} 4 V60 M{x} 38 A16 16 0 0 1 {x+32} 38 V60", 36)

def L(x):  return (f"M{x} 20 V60 H{x+24}", 24)
def C(x):  return (f"M{x+34.1} 25.9 A20 20 0 1 0 {x+34.1} 54.1", 36)
def U(x):  return (f"M{x} 20 V44 A14 14 0 0 0 {x+28} 44 V20", 28)
def Y(x):  return (f"M{x} 20 L{x+15} 40 L{x+30} 20 M{x+15} 40 V60", 30)
def E(x):  return (f"M{x+24} 20 H{x} V60 H{x+24} M{x} 40 H{x+20}", 24)
def I(x):  return (f"M{x+2} 20 V60", 4)
def G(x):  return (f"M{x+34.1} 25.9 A20 20 0 1 0 {x+40} 40 H{x+24}", 40)
def H(x):  return (f"M{x} 20 V60 M{x+28} 20 V60 M{x} 40 H{x+28}", 28)

def p(x):
    return (f"M{x} 22 V78 M{x} 40 A20 20 0 1 1 {x+40} 40 A20 20 0 1 1 {x} 40", 44)

def w(x):
    return (f"M{x} 22 L{x+12} 60 L{x+24} 30 L{x+36} 60 L{x+48} 22", 48)

def P(x):  return (f"M{x} 60 V20 H{x+16} A10 10 0 0 1 {x+16} 40 H{x}", 28)
def W(x):  return (f"M{x} 20 L{x+10} 60 L{x+20} 30 L{x+30} 60 L{x+40} 20", 40)


# Added for Overherd, same monoline style.
def v(x):
    return (f"M{x} 22 L{x+18} 60 L{x+36} 22", 36)

def d(x):
    return (f"M{x+40} 40 A20 20 0 1 0 {x} 40 A20 20 0 1 0 {x+40} 40 Z M{x+40} 4 V60", 44)

def V(x):  return (f"M{x} 20 L{x+16} 60 L{x+32} 20", 32)
def D(x):  return (f"M{x} 20 H{x+10} A20 20 0 0 1 {x+10} 60 H{x} Z", 30)


# ---- radar helpers (Overherd round 3)
import math as _m

def _scallop(cx, cy, R, n, bulge=1.15, rot=0.0):
    """A circle whose edge is n wool bumps (each an arc bulging outward)."""
    pts = [(cx + R * _m.cos(rot + 2 * _m.pi * k / n), cy + R * _m.sin(rot + 2 * _m.pi * k / n)) for k in range(n)]
    chord = 2 * R * _m.sin(_m.pi / n)
    rb = chord / 2 * bulge
    d = f"M{pts[0][0]:.2f} {pts[0][1]:.2f} "
    for k in range(1, n + 1):
        x, y = pts[k % n]
        d += f"A{rb:.2f} {rb:.2f} 0 0 1 {x:.2f} {y:.2f} "
    return d + "Z"

def _polar(cx, cy, r, deg):
    a = _m.radians(deg)
    return cx + r * _m.cos(a), cy + r * _m.sin(a)

def _sweep(cx, cy, r, deg_end, span=55, width=3.5):
    """The sweep: a faint wedge trailing a bright line."""
    x1, y1 = _polar(cx, cy, r, deg_end)
    x0, y0 = _polar(cx, cy, r, deg_end - span)
    return (f'<path d="M{cx} {cy} L{x0:.2f} {y0:.2f} A{r} {r} 0 0 1 {x1:.2f} {y1:.2f} Z" fill="var(--accent, currentColor)" fill-opacity="0.28"/>'
            f'<path d="M{cx} {cy} L{x1:.2f} {y1:.2f}" stroke="var(--accent, currentColor)" stroke-width="{width}" stroke-linecap="round"/>')

def _mini_sheep(x, y, k=1.0, fill="currentColor"):
    """A tiny sheep blip (about 16 x 11 units at k=1), facing right."""
    return (f'<g transform="translate({x} {y}) scale({k})" fill="{fill}">'
            f'<circle cx="-4" cy="0" r="3"/><circle cx="0" cy="-1.6" r="3.3"/><circle cx="4" cy="0" r="3"/><circle cx="0" cy="1.4" r="3"/>'
            f'<ellipse cx="7.8" cy="-1.4" rx="2" ry="2.6" transform="rotate(20 7.8 -1.4)"/>'
            f'<path d="M-3 3.6 V7 M3 3.6 V7" stroke="{fill}" stroke-width="1.8" stroke-linecap="round"/></g>')

_A_SWEEP = _sweep(32, 38, 15.5, 25)
_B_SWEEP = _sweep(29, 37, 17, -40)
_C_SWEEP = _sweep(25, 37, 13, -30, span=50, width=3)
_D_SWEEP = _sweep(32, 32, 24.5, -28, span=62)
_B_EDGE = _scallop(29, 37, 22, 15, bulge=1.45, rot=0.2)
_D_SHEEP = _mini_sheep(16, 38, 0.95) + _mini_sheep(31, 49, 0.95) + _mini_sheep(34.5, 16.5, 1.0, "var(--accent, currentColor)")

# -------------------------------------------------------------------- icons
# 64x64, drawn to read at 16px. Lines in currentColor; the accent part in
# var(--accent, currentColor), so one-color use just works.
ICONS = {
    # Round 3: a scope (passive sonar) inside a sheep.
    # 1. The sheep's face, front view, is the scope.
    "scopehead": f"""
  <path d="M15 31 C9 26 2 27 2 32 C2 37 9 38 15 35 Z M49 31 C55 26 62 27 62 32 C62 37 55 38 49 35 Z" fill="currentColor"/>
  {_A_SWEEP}
  <circle cx="32" cy="38" r="18" fill="none" stroke="currentColor" stroke-width="4.5"/>
  <circle cx="18.5" cy="25" r="5.5" fill="currentColor"/><circle cx="25" cy="20" r="6" fill="currentColor"/><circle cx="32.5" cy="18.5" r="6" fill="currentColor"/><circle cx="40" cy="20" r="6" fill="currentColor"/><circle cx="46" cy="25" r="5.5" fill="currentColor"/>
  <circle cx="22" cy="40" r="2.8" fill="currentColor"/><circle cx="29" cy="49" r="2.8" fill="currentColor"/>
  <circle cx="42.5" cy="34.6" r="3.4" fill="var(--accent, currentColor)"/>""",
    # 2. A sheep seen from overhead: the fleece is the scope's edge.
    "fleecescope": f"""
  <path d="{_B_EDGE}" fill="none" stroke="currentColor" stroke-width="4" stroke-linejoin="round"/>
  <g transform="rotate(-42 52 12)"><ellipse cx="52" cy="12" rx="4.6" ry="6.6" fill="currentColor"/>
  <ellipse cx="46" cy="11" rx="3.2" ry="1.7" fill="currentColor"/><ellipse cx="58" cy="11" rx="3.2" ry="1.7" fill="currentColor"/></g>
  {_B_SWEEP}
  <circle cx="29" cy="37" r="9" fill="none" stroke="currentColor" stroke-width="2.6"/>
  <circle cx="18" cy="42" r="2.8" fill="currentColor"/><circle cx="34" cy="50" r="2.8" fill="currentColor"/>
  <circle cx="31" cy="24" r="3.6" fill="var(--accent, currentColor)"/>""",
    # 3. A side-view sheep whose body is the screen.
    "bodyscope": f"""
  <path d="M9 47 C3 46 2 39 6 36 C2 31 6 24 13 26 C14 19 23 17 27 22 C30 16 40 17 41 24 C47 23 51 29 48 34 C52 38 49 46 43 46 C41 50 34 51 31 47 C27 51 19 51 17 47 C15 49 11 49 9 47 Z" fill="none" stroke="currentColor" stroke-width="4" stroke-linejoin="round"/>
  <path d="M17 50 V59 M37 50 V59" fill="none" stroke="currentColor" stroke-width="4.5" stroke-linecap="round"/>
  <ellipse cx="53" cy="34" rx="6.5" ry="9" transform="rotate(24 53 34)" fill="currentColor"/>
  <ellipse cx="59.5" cy="24" rx="4.4" ry="2.3" transform="rotate(-28 59.5 24)" fill="currentColor"/>
  {_C_SWEEP}
  <circle cx="14" cy="38" r="2.6" fill="currentColor"/><circle cx="29" cy="44" r="2.6" fill="currentColor"/>
  <circle cx="29.7" cy="28.2" r="3.2" fill="var(--accent, currentColor)"/>""",
    # 4. A round scope where the blips are the herd, one lit.
    "herdscope": f"""
  <circle cx="32" cy="32" r="27" fill="none" stroke="currentColor" stroke-width="4"/>
  <circle cx="32" cy="32" r="14" fill="none" stroke="currentColor" stroke-width="2.4" stroke-opacity="0.55"/>
  {_D_SWEEP}
  {_D_SHEEP}""",
    # Earmark's ear tag, smaller, with two signal arcs: an electronic ear tag
    # being read from a distance. The herd (Earmark's family) + overheard.
    "tagsignal": """
  <g transform="translate(3 19) scale(0.7)">
  <path fill-rule="evenodd" fill="currentColor" d="M24 11 A8 8 0 0 1 40 11 V17 C40 22 54 22 54 33 V52 A6 6 0 0 1 48 58 H41 L32 49 L23 58 H16 A6 6 0 0 1 10 52 V33 C10 22 24 22 24 17 Z M35.5 11 A3.5 3.5 0 1 0 28.5 11 A3.5 3.5 0 1 0 35.5 11 Z"/>
  </g>
  <path d="M30.5 10.6 A16.5 16.5 0 0 1 42.4 22.5 M32.6 1.6 A26.5 26.5 0 0 1 51.4 20.4" fill="none" stroke="var(--accent, currentColor)" stroke-width="4.5" stroke-linecap="round"/>""",
    # An ear, with one lit point where the sound lands: overheard.
    "ear": """
  <path d="M14 26 C14 13 25 4 38 4 C51 4 58 13 58 24 C58 34 51 38 48 45 C45 53 41 60 31 60 C24 60 19 56 18 50" fill="none" stroke="currentColor" stroke-width="5" stroke-linecap="round"/>
  <path d="M31 27 C31 20 35 15 41 15 C47 15 50 20 49 26 C48 32 41 33 41 40" fill="none" stroke="var(--accent, currentColor)" stroke-width="5" stroke-linecap="round"/>""",
    # A sheep bell (the flared, box-shaped kind), its clapper lit: the bell
    # you hear from across the field.
    "bell": """
  <path d="M26 13 V9 A6 6 0 0 1 38 9 V13" fill="none" stroke="currentColor" stroke-width="4.5" stroke-linecap="round"/>
  <path d="M19 13 H45 L52 48 A4 4 0 0 1 48 53 H16 A4 4 0 0 1 12 48 Z" fill="none" stroke="currentColor" stroke-width="5" stroke-linejoin="round"/>
  <circle cx="32" cy="57" r="5.5" fill="var(--accent, currentColor)"/>""",
    # The "o" of overherd with a notification badge over it: something needs you.
    "badge": """
  <circle cx="29" cy="37" r="20.5" fill="none" stroke="currentColor" stroke-width="7"/>
  <circle cx="54" cy="11" r="8" fill="var(--accent, currentColor)"/>""",
    # A sound waveform: five voices, one louder and lit. Overheard; each bar an
    # agent; and a bar is where it lives (and how it shows usage).
    "chorus": """
  <path d="M8 27 V37 M20 20 V44 M32 25 V39 M56 28 V36" fill="none" stroke="currentColor" stroke-width="7" stroke-linecap="round"/>
  <path d="M44 7 V57" fill="none" stroke="var(--accent, currentColor)" stroke-width="7" stroke-linecap="round"/>""",
    # A sheep, its face lit: the one calling you.
    "sheep": """
  <path d="M9 47 C3 46 2 39 6 36 C2 31 6 24 13 26 C14 19 23 17 27 22 C30 16 40 17 41 24 C47 23 51 29 48 34 C52 38 49 46 43 46 C41 50 34 51 31 47 C27 51 19 51 17 47 C15 49 11 49 9 47 Z" fill="currentColor"/>
  <path d="M17 49 V58 M37 49 V58" fill="none" stroke="currentColor" stroke-width="4.5" stroke-linecap="round"/>
  <ellipse cx="51.5" cy="35" rx="7" ry="9.5" transform="rotate(24 51.5 35)" fill="var(--accent, currentColor)"/>
  <ellipse cx="59" cy="24.5" rx="5" ry="2.6" transform="rotate(-28 59 24.5)" fill="var(--accent, currentColor)"/>""",
    # The flock from overhead: sheep as dots, one calling out (lit, pinging).
    "flock": """
  <circle cx="9" cy="47" r="5.5" fill="currentColor"/>
  <circle cx="22" cy="57" r="5.5" fill="currentColor"/>
  <circle cx="23" cy="43" r="5.5" fill="currentColor"/>
  <circle cx="37" cy="53" r="5.5" fill="currentColor"/>
  <circle cx="44" cy="22" r="6.5" fill="var(--accent, currentColor)"/>
  <path d="M34.5 15.5 A11.5 11.5 0 0 0 34.5 28.5 M53.5 15.5 A11.5 11.5 0 0 1 53.5 28.5" fill="none" stroke="var(--accent, currentColor)" stroke-width="4" stroke-linecap="round"/>""",
}

# ----------------------------------------------------------------- options
OVERHERD = [o, v, e, r, h, e, r, d]
OPTIONS = [
    # Round 4: palettes for Herd on the scope.
    {
        "slug": "alternatives/palettes/1-signal", "name": "1 Signal", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#C2412F",
        "palette": [('Night', '#11161C', 'background'), ('Signal', '#FF7A66', 'accent'), ('Phosphor', '#9BE15D', 'highlight'), ('Mist', '#E8F1EE', 'text')],
    },
    {
        "slug": "alternatives/palettes/2-earmark-pair", "name": "2 Earmark pair", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#2F7F70",
        "palette": [('Charcoal', '#15181D', 'background'), ('Verdigris', '#6FB6A8', 'accent'), ('Copper', '#E0844A', 'highlight'), ('Linen', '#EEE8DF', 'text')],
    },
    {
        "slug": "alternatives/palettes/3-phosphor", "name": "3 Phosphor", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#3E7D12",
        "palette": [('Scope green', '#0C1A10', 'background'), ('Phosphor', '#9BE15D', 'accent'), ('Signal', '#FF7A66', 'highlight'), ('Mist', '#E4F2E4', 'text')],
    },
    {
        "slug": "alternatives/palettes/4-amber-crt", "name": "4 Amber CRT", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#9A5F0E",
        "palette": [('Umber', '#15110B', 'background'), ('Amber', '#FFB547', 'accent'), ('Teal', '#7FD1C7', 'highlight'), ('Parchment', '#F2EADB', 'text')],
    },
    {
        "slug": "alternatives/palettes/5-slate-aurora", "name": "5 Slate + Aurora", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#86607F",
        "palette": [('Slate', '#2E3440', 'background'), ('Aurora', '#B48EAD', 'accent'), ('Glass', '#88C0D0', 'highlight'), ('Snow', '#ECEFF4', 'text')],
    },
    {
        "slug": "alternatives/palettes/6-ink-iris", "name": "6 Ink + Iris", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#6A55D9",
        "palette": [('Ink', '#14161D', 'background'), ('Iris', '#9F8CFF', 'accent'), ('Lamp', '#F0A848', 'highlight'), ('Parchment', '#EFE7DA', 'text')],
    },
    {
        "slug": "alternatives/palettes/7-lime-scope", "name": "7 Lime scope", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#5E7A0A",
        "palette": [('Field', '#0F2414', 'background'), ('Lime', '#C6F23C', 'accent'), ('Signal', '#FF7A66', 'highlight'), ('Dew', '#ECF5E6', 'text')],
    },
    {
        "slug": "alternatives/palettes/8-daylight", "name": "8 Daylight", "icon": "herdscope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#D9503C",
        "palette": [('Wool', '#F4EFE6', 'background'), ('Deep coral', '#D9503C', 'accent'), ('Slate', '#2E3440', 'highlight'), ('Ink', '#1A1D24', 'text')],
    },
    {
        "slug": "alternatives/scopehead", "name": "Scope head", "icon": "scopehead", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#3E7D12",
        "palette": [("Night field", "#0F1A14", "background"), ("Phosphor", "#9BE15D", "accent"),
                    ("Lamp", "#F0A848", "highlight"), ("Wool", "#F3EFE6", "text")],
    },
    {
        "slug": "alternatives/fleecescope", "name": "Fleece scope", "icon": "fleecescope", "letters": OVERHERD,
        "stroke": 7, "underline": False, "accent_on_light": "#16796F",
        "palette": [("Deep water", "#0D1B2A", "background"), ("Sonar", "#4FD1C5", "accent"),
                    ("Lamp", "#F0A848", "highlight"), ("Wool", "#F2EFE8", "text")],
    },
    {
        "slug": "alternatives/bodyscope", "name": "Body scope", "icon": "bodyscope", "letters": OVERHERD,
        "stroke": 8, "underline": False, "accent_on_light": "#9A5F0E",
        "palette": [("Moss", "#17201A", "background"), ("Lamp", "#F0A848", "accent"),
                    ("Lichen", "#A9C46B", "highlight"), ("Wool", "#F3EFE6", "text")],
    },
    {
        "slug": "herdscope", "name": "Herd on the scope", "icon": "herdscope", "letters": OVERHERD, "picked": True, "lockup_scale": 0.6, "lockup_dy": 8,
        "stroke": 7, "underline": False, "accent_on_light": "#C2412F",
        "palette": [("Night", "#11161C", "background"), ("Signal", "#FF7A66", "accent"),
                    ("Phosphor", "#9BE15D", "highlight"), ("Mist", "#E8F1EE", "text")],
    },
    {
        "slug": "alternatives/tagsignal",
        "name": "Tag signal",
        "icon": "tagsignal",
        "letters": OVERHERD,
        "descender": False,
        "stroke": 8,
        "underline": False,
        "accent_on_light": "#2F7F70",
        "palette": [("Charcoal", "#15181D", "background"), ("Verdigris", "#6FB6A8", "accent"),
                    ("Copper", "#E0844A", "highlight"), ("Linen", "#EEE8DF", "text")],
    },
    {
        "slug": "alternatives/chorus",
        "name": "Chorus",
        "icon": "chorus",
        "letters": OVERHERD,
        "stroke": 7,
        "underline": False,
        "accent_on_light": "#7A4FB5",
        "palette": [("Peat", "#1A1620", "background"), ("Heather", "#B08AE0", "accent"),
                    ("Gorse", "#E6C15A", "highlight"), ("Fleece", "#F2EDE6", "text")],
    },
    {
        "slug": "alternatives/sheep",
        "name": "Sheep",
        "icon": "sheep",
        "letters": OVERHERD,
        "stroke": 8,
        "underline": False,
        "accent_on_light": "#9A5F0E",
        "palette": [("Moss", "#17201A", "background"), ("Lamp", "#F0A848", "accent"),
                    ("Lichen", "#A9C46B", "highlight"), ("Wool", "#F3EFE6", "text")],
    },
    {
        "slug": "alternatives/badge",
        "name": "Badge",
        "icon": "badge",
        "letters": OVERHERD,
        "stroke": 7,
        "underline": False,
        "accent_extra": "M50 13 L50 13",
        "accent_on_light": "#7A4FB5",
        "palette": [("Peat", "#1A1620", "background"), ("Heather", "#B08AE0", "accent"),
                    ("Gorse", "#E6C15A", "highlight"), ("Fleece", "#F2EDE6", "text")],
    },
    {
        "slug": "alternatives/flock",
        "name": "Flock",
        "icon": "flock",
        "letters": OVERHERD,
        "stroke": 8,
        "underline": True,
        "accent_on_light": "#C2412F",
        "palette": [("Night", "#0E1A17", "background"), ("Signal", "#FF7A66", "accent"),
                    ("Meadow", "#8FCB8B", "highlight"), ("Mist", "#E8F1EE", "text")],
    },
    # Dropped before the pick (kept as a record): the ear read as a question
    # mark, the sheep bell as a shopping bag or kettlebell.
    {
        "slug": "alternatives/dropped/ear",
        "name": "Ear (dropped)",
        "icon": "ear",
        "letters": OVERHERD,
        "stroke": 6,
        "underline": False,
        "palette": [("Peat", "#1A1620", "background"), ("Heather", "#B08AE0", "accent"),
                    ("Gorse", "#E6C15A", "highlight"), ("Fleece", "#F2EDE6", "text")],
    },
    {
        "slug": "alternatives/dropped/bell",
        "name": "Sheep bell (dropped)",
        "icon": "bell",
        "letters": [O, V, E, R, H, E, R, D],
        "stroke": 4,
        "gap": 14,
        "underline": False,
        "palette": [("Soot", "#1B1A18", "background"), ("Brass", "#D3A549", "accent"),
                    ("Pine", "#5E9C82", "highlight"), ("Bone", "#F2EDE2", "text")],
    },
]


def icon_svg(body, size=64, color=None, accent=None):
    style = ""
    if color or accent:
        style = f' style="color:{color or "currentColor"};--accent:{accent or color or "currentColor"}"'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="{size}" height="{size}"{style}>'
            f'{resolve_accent(body, accent or color)}\n</svg>\n')


def resolve_accent(body, accent):
    # rsvg doesn't do CSS variables; spell the accent out when one is given.
    return body.replace("var(--accent, currentColor)", accent or "currentColor")


def wordmark(option):
    gap = option.get("gap", 10)
    d, width = word(option["letters"], gap=gap)
    stroke = option["stroke"]
    under = ""
    height = 84 if option.get("descender") else 72
    if option.get("accent_extra"):
        under += f'<path d="{option["accent_extra"]}" fill="none" stroke="ACCENT" stroke-width="{stroke + 4}" stroke-linecap="round"/>'
    if option["underline"]:
        under = f'<path d="M8 {height + 4} H{width}" stroke="ACCENT" stroke-width="{stroke + 1}" stroke-linecap="round"/>'
        height += 14
    return d, width + 8, height, stroke, under


def wordmark_svg(option, color="currentColor", accent="currentColor"):
    d, width, height, stroke, under = wordmark(option)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width * 2}" height="{height * 2}">'
            f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{stroke}" stroke-linecap="round" stroke-linejoin="round"/>'
            f'{under.replace("ACCENT", accent)}</svg>\n')


def sheet_svg(option):
    """A 1200x760 preview: icon big, icon small sizes, wordmark on dark and
    light, the palette, the icon as a start button on a bar, and the
    one-color icon in several theme colors."""
    pal = {role: hexv for _, hexv, role in option["palette"]}
    bg, accent, hi, text = pal["background"], pal["accent"], pal["highlight"], pal["text"]
    body = ICONS[option["icon"]]
    d, ww, wh, stroke, under = wordmark(option)
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="760" viewBox="0 0 1200 760" '
           f'font-family="JetBrainsMono Nerd Font, Liberation Mono, monospace">',
           f'<rect width="1200" height="760" fill="{bg}"/>']
    # Big icon
    out.append(f'<g transform="translate(60 60) scale(5)" style="color:{text}">{resolve_accent(body, accent)}</g>')
    # Small sizes
    x = 420
    for size in (64, 32, 24, 16):
        out.append(f'<g transform="translate({x} {60 + (64 - size)}) scale({size / 64})" style="color:{text}">{resolve_accent(body, accent)}</g>')
        out.append(f'<text x="{x}" y="150" fill="{text}" opacity="0.6" font-size="13">{size}px</text>')
        x += size + 40
    # Wordmark on dark
    scale = min(560 / ww, 3.0)  # short names: cap so tall letters stay on the sheet
    out.append(f'<g transform="translate(420 190) scale({scale:.3f})">'
               f'<path d="{d}" fill="none" stroke="{text}" stroke-width="{stroke}" stroke-linecap="round" stroke-linejoin="round"/>'
               f'{under.replace("ACCENT", accent)}</g>')
    # Light panel with wordmark and icon in background color
    out.append(f'<rect x="60" y="420" width="520" height="150" rx="14" fill="{text}"/>')
    out.append(f'<g transform="translate(90 455) scale(1.25)" style="color:{bg}">{resolve_accent(body, accent)}</g>')
    s2 = min(340 / ww, 1.8)  # short names: cap so the word stays inside the panel
    out.append(f'<g transform="translate(200 {470 - 10 * s2:.1f}) scale({s2:.3f})">'
               f'<path d="{d}" fill="none" stroke="{bg}" stroke-width="{stroke}" stroke-linecap="round" stroke-linejoin="round"/>'
               f'{under.replace("ACCENT", accent)}</g>')
    # Palette
    x = 620
    for name, hexv, role in option["palette"]:
        out.append(f'<rect x="{x}" y="420" width="120" height="96" rx="12" fill="{hexv}" stroke="{text}" stroke-opacity="0.25"/>')
        out.append(f'<text x="{x}" y="540" fill="{text}" font-size="15">{name}</text>')
        out.append(f'<text x="{x}" y="560" fill="{text}" opacity="0.7" font-size="13">{hexv}</text>')
        out.append(f'<text x="{x}" y="578" fill="{text}" opacity="0.5" font-size="13">{role}</text>')
        x += 135
    # A bar with the icon as the start button
    out.append(f'<rect x="0" y="690" width="1200" height="70" fill="#000" opacity="0.35"/>')
    out.append(f'<g transform="translate(24 703) scale(0.69)" style="color:{text}">{resolve_accent(body, accent)}</g>')
    for i, w in enumerate((210, 210, 210)):
        bx = 300 + i * 220
        out.append(f'<rect x="{bx}" y="702" width="{w}" height="46" rx="8" fill="{text}" opacity="{0.16 if i == 1 else 0.06}"/>')
        out.append(f'<rect x="{bx + 14}" y="716" width="18" height="18" rx="4" fill="{text}" opacity="0.5"/>')
        out.append(f'<rect x="{bx + 44}" y="721" width="{w - 70}" height="8" rx="4" fill="{text}" opacity="0.45"/>')
    out.append(f'<rect x="{300 + 220 + 20}" y="744" width="170" height="4" rx="2" fill="{accent}"/>')
    # One-color icon following theme colors
    x = 60
    out.append(f'<text x="60" y="618" fill="{text}" opacity="0.6" font-size="13">one color, following themes:</text>')
    for color in ("#F8F8F2", "#A6E3A1", "#7AA2F7", "#EBDBB2", "#F5C2E7", "#E0DEF4", "#1E1E2E"):
        out.append(f'<rect x="{x}" y="630" width="48" height="48" rx="8" fill="{"#E6E6E6" if color == "#1E1E2E" else "#16161E"}"/>')
        out.append(f'<g transform="translate({x + 8} 638) scale(0.5)" style="color:{color}">{resolve_accent(body, color)}</g>')
        x += 58
    out.append(f'<text x="1140" y="660" text-anchor="end" fill="{text}" font-size="34" opacity="0.9">{option["name"]}</text>')
    out.append('</svg>\n')
    return "\n".join(out)


def lockup_svg(option, text, accent):
    """The icon and the wordmark side by side, for the README's header."""
    body = resolve_accent(ICONS[option["icon"]], accent)
    d, ww, wh, stroke, under = wordmark(option)
    # The wordmark's height matched to the mark's. The starter's default (64/86)
    # suits a square mark beside an underlined wordmark; Locus's arc is 32
    # units tall, so its ascenders (y 4 to 60) are scaled to match and the
    # baseline sits on the arc's feet.
    scale = option.get("lockup_scale", 64 / 86)
    dy = option.get("lockup_dy", 2)
    width = 64 + 18 + ww * scale
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:.0f} 64" width="{width * 3:.0f}" height="192">'
            f'<g style="color:{text}">{body}</g>'
            f'<g transform="translate(82 {dy:.2f}) scale({scale:.4f})">'
            f'<path d="{d}" fill="none" stroke="{text}" stroke-width="{stroke}" stroke-linecap="round" stroke-linejoin="round"/>'
            f'{under.replace("ACCENT", accent)}</g></svg>\n')


def tile_svg(option, background, text, accent):
    """The icon on a rounded tile: an app icon that reads on any background.
    Colours written out (no currentColor): Qt's SVG renderer, which draws the
    plugin's notification picture from this file, paints currentColor black."""
    body = resolve_accent(ICONS[option["icon"]], accent).replace("currentColor", text)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="256" height="256">'
            f'<rect width="64" height="64" rx="14" fill="{background}"/>'
            f'<g transform="translate(9 9) scale(0.72)">{body}</g></svg>\n')


def luminance(hexv):
    def channel(c):
        c = c / 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    h = hexv.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4))
    return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)


def contrast(a, b):
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def contrast_report(option):
    """Prints the contrasts that matter; flags the ones too low."""
    pal = {role: hexv for _, hexv, role in option["palette"]}
    checks = [
        ("text on background", pal["text"], pal["background"], 4.5),
        ("accent on background", pal["accent"], pal["background"], 3.0),
        ("accent on white (light lockup)", option.get("accent_on_light", pal["accent"]), "#FFFFFF", 3.0),
        ("background ink on white (light lockup)", pal["background"], "#FFFFFF", 4.5),
    ]
    for label, fg, bg, want in checks:
        ratio = contrast(fg, bg)
        flag = "" if ratio >= want else f"   <-- below {want}:1"
        print(f"    {label:40s} {ratio:5.2f}:1{flag}")


def main():
    for option in OPTIONS:
        folder = HERE / option["slug"]
        folder.mkdir(parents=True, exist_ok=True)
        body = ICONS[option["icon"]]
        pal = {role: hexv for _, hexv, role in option["palette"]}
        (folder / "icon.svg").write_text(icon_svg(body))
        (folder / "icon-color.svg").write_text(icon_svg(body, color=pal["text"], accent=pal["accent"]))
        (folder / "wordmark.svg").write_text(wordmark_svg(option))
        (folder / "wordmark-color.svg").write_text(wordmark_svg(option, color=pal["text"], accent=pal["accent"]))
        if option.get("picked"):
            (folder / "lockup-dark.svg").write_text(lockup_svg(option, pal["text"], pal["accent"]))
            # A deeper accent where it sits on white, so the mark's point keeps 3:1.
            (folder / "lockup-light.svg").write_text(lockup_svg(option, pal["background"], option.get("accent_on_light", pal["accent"])))
            (folder / "tile.svg").write_text(tile_svg(option, pal["background"], pal["text"], pal["accent"]))
            # The repo's own icon (marketplace listings, the README).
            (HERE.parent / "icon.svg").write_text(tile_svg(option, pal["background"], pal["text"], pal["accent"]))
        sheet = folder / "preview.svg"
        sheet.write_text(sheet_svg(option))
        subprocess.run(["rsvg-convert", "-w", "1200", "-o", str(folder / "preview.png"), str(sheet)], check=True)
        sheet.unlink()
        print("built", option["slug"])
        contrast_report(option)


if __name__ == "__main__":
    # It takes no arguments: any argument (--help included) would otherwise
    # still build every option into this script's own folder.
    if len(sys.argv) > 1:
        print(__doc__ or "brand_starter.py: run with no arguments; it builds the OPTIONS into its own folder.")
        sys.exit(0)
    main()
