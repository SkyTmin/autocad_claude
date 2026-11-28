#!/usr/bin/env python3
"""Render the quick command tables in src/lisp/README.md as a phone-first SVG."""
import argparse
import re
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PALETTES = [
    ("#74dcff", "#393a94", "#25255f", "#c0efff"),
    ("#91f6a4", "#246e62", "#204b4e", "#d1ffdf"),
    ("#dfa7ff", "#743f9f", "#492970", "#f3d8ff"),
    ("#ffce78", "#85476c", "#5e355a", "#ffdfb1"),
]
W = 900


def groups(markdown):
    section = markdown.split("## 🎮 Быстрое меню команд\n", 1)[1].split("\n<details>", 1)[0]
    out = []
    for line in section.splitlines():
        if line.startswith("### "):
            out.append((line.split(" ", 2)[2], []))
        if line.startswith("|") and out and line.startswith("| ["):
            cmd, task, result = (x.strip() for x in line.strip("|").split("|", 2))
            cmd = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", cmd).replace("`", "")
            out[-1][1].append((cmd, task, result))
    if not out or not all(rows for _, rows in out):
        raise ValueError("Quick menu has an empty or missing command group")
    return out


def render(sections):
    H = 236 + sum(79 + 67 * len(rows) for _, rows in sections) + 182
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" role="img" aria-label="Меню команд Civil 3D">', """
<defs>
 <linearGradient id="bg" x2="0" y2="1" gradientUnits="objectBoundingBox"><stop stop-color="#251452"/><stop offset="1" stop-color="#130e31"/></linearGradient>
 <linearGradient id="rim" x2="0" y2="1"><stop stop-color="#b681ff"/><stop offset="1" stop-color="#4b308e"/></linearGradient>
 <linearGradient id="pink" x2="0" y2="1"><stop stop-color="#ff8bd6"/><stop offset="1" stop-color="#e650a8"/></linearGradient>
 <pattern id="tiles" width="46" height="46" patternUnits="userSpaceOnUse">
  <path d="M0 0h46v46" fill="none" stroke="#d4b2ff" stroke-opacity=".1" stroke-width="1.3"/>
  <circle cx="23" cy="23" r="1.6" fill="#c6a8ff" fill-opacity=".14"/>
 </pattern>
</defs>
<style>text{font-family:'DejaVu Sans',Arial,sans-serif}.bold{font-weight:700}.code{font-family:'DejaVu Sans Mono',monospace;font-weight:700}</style>
"""]
    def rect(x, y, w, h, r, color, stroke=None, sw=1):
        attrs = f' stroke="{stroke}" stroke-width="{sw}"' if stroke else ''
        parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{color}"{attrs}/>')
    def label(x, y, value, size, color="#fff", cls="bold", mid=False, outline=None):
        extra = ' text-anchor="middle"' if mid else ''
        if outline:
            extra += f' stroke="{outline}" stroke-width="7" stroke-linejoin="round" paint-order="stroke"'
        parts.append(f'<text x="{x}" y="{y}" font-size="{size}" fill="{color}" class="{cls}"{extra}>{escape(value)}</text>')

    rect(0, 0, W, H, 38, "url(#bg)")
    rect(0, 0, W, H, 38, "url(#tiles)")
    rect(21, 24, 858, H - 44, 35, "#0e0b26")
    rect(21, 17, 858, H - 45, 35, "url(#rim)", "#110d2f", 5)
    rect(32, 28, 836, H - 67, 28, "#201440")
    rect(32, 28, 836, H - 67, 28, "url(#tiles)")
    for x in (47, 853):
        for y in (44, H - 55):
            parts.append(f'<circle cx="{x}" cy="{y}" r="6" fill="#f4bc72" stroke="#50355d" stroke-width="2"/>')
    for x, y, s, c in [(115,119,18,"#ffe593"), (164,146,9,"#adf4ff"), (788,118,18,"#ffe593"), (732,151,9,"#ffb8ec")]:
        parts.append(f'<path d="M{x} {y-s} q2 {s-2} {s} {s} q-{s-2} 2 -{s} {s} q-2 -{s-2} -{s} -{s} q{s-2} -2 {s} -{s}z" fill="{c}"/>')
    rect(278, 42, 344, 47, 13, "#321341")
    rect(278, 37, 344, 47, 13, "url(#pink)", "#552053", 3)
    label(450, 68, "ГЕОДЕЗИЯ  /  CIVIL 3D", 22, "#441548", mid=True)
    label(450, 146, "МЕНЮ КОМАНД", 60, "#fff7ff", mid=True, outline="#100b31")
    label(450, 188, "Найди задачу → введи команду", 27, "#e2cffb", cls="", mid=True)

    y = 221
    for i, (title, rows) in enumerate(sections):
        accent, header, shade, light = PALETTES[i % len(PALETTES)]
        gh = 67 + 67 * len(rows)
        rect(49, y + 6, 802, gh, 21, "#100c2c")
        rect(49, y, 802, gh, 21, shade, accent, 2)
        rect(56, y + 7, 788, 47, 14, header)
        rect(66, y + 16, 37, 29, 9, accent)
        label(84, y + 37, f"{i+1:02d}", 17, "#241744", "code", True)
        label(118, y + 39, title, 28)
        for j, (code, task, _) in enumerate(rows):
            top = y + 61 + 67 * j
            rect(57, top, 786, 58, 11, "#211a40" if j % 2 == 0 else "#2b2150")
            rect(67, top + 8, 244, 42, 11, accent, "#14102a", 2)
            label(189, top + 36, code, 24, "#231539", "code", True)
            size = 25 if len(task) <= 35 else 22
            label(328, top + 37, task, size, light)
        y += gh + 12

    rect(49, y + 4, 802, 119, 20, "#100c29")
    rect(49, y, 802, 119, 20, "#302154", "#7358a1", 2)
    label(70, y + 30, "APPLOAD → LWDEEP и RZ загружаются вручную", 21, "#f1dbff")
    label(70, y + 64, "LWDEEP: правка блока видна и вне выделения", 21, "#e4d3ff", cls="")
    label(70, y + 96, "RZ: меняет Z точек. Только тестовая копия DWG", 21, "#ffdfb1", cls="")
    parts.append("</svg>")
    return "\n".join(parts) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--readme", type=Path, default=ROOT / "src/lisp/README.md")
    ap.add_argument("--output", type=Path, default=ROOT / "src/lisp/command-menu.svg")
    ap.add_argument("--check", action="store_true", help="Fail if the saved SVG is out of date")
    args = ap.parse_args()
    data = render(groups(args.readme.read_text(encoding="utf-8")))
    if args.check:
        if args.output.read_text(encoding="utf-8") != data:
            ap.exit(1, "Command menu is out of date\n")
    else:
        args.output.write_text(data, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
