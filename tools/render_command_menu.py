#!/usr/bin/env python3
"""Render the file index and command cards from src/lisp/README.md."""
import argparse
import re
import unicodedata
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
W = 900
ACCENTS = ("#79dfff", "#a4f5a8", "#dfa9ff", "#ffd082")
TITLE = "## 🎮 Быстрое меню команд"


def clean(value):
    return re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", value).replace("`", "").replace("**", "")


def parse(source):
    section = source.split(TITLE, 1)[1].split("\n## ", 1)[0]
    index, cards = [], []
    rows = None
    for ln in section.splitlines():
        if ln.startswith("### "):
            head = ln[4:]
            if " · " in head:
                file, title = head.split(" · ", 1)
                rows = []
                cards.append((file, title, rows))
            else:
                rows = None
        if ln.startswith("| [") and rows is None:
            index.append(tuple(clean(x.strip()) for x in ln.strip("|").split("|")))
        if rows is not None and ln.startswith(("| `", "| Автозагрузка")):
            parts = tuple(clean(x.strip()) for x in ln.strip("|").split("|"))
            if len(parts) != 3:
                raise ValueError(f"Expected three columns: {ln}")
            rows.append(parts)
    if [f for f, _ in index] != [f for f, *_ in cards] or not all(c[2] for c in cards):
        raise ValueError("The file index and command cards do not match")
    return index, cards


def wrap(s, capacity=48):
    def units(word):
        return sum(1.25 if c in "ШЩЖМФЫЮW@" else .65 if c in " .,il!:'" else 1 for c in word if not unicodedata.combining(c))
    line = []
    result = []
    for word in s.split():
        if line and units(" ".join(line + [word])) > capacity:
            result.append(" ".join(line))
            line = []
        line.append(word)
    return result + ([" ".join(line)] if line else [])


def rect(x, y, w, h, radius, color, stroke="none"):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{radius}" fill="{color}" stroke="{stroke}" stroke-width="2"/>'


def label(x, y, txt, size=28, color="#fff", bold=False, mono=False, mid=False):
    font = "DejaVu Sans Mono" if mono else "DejaVu Sans"
    return (f'<text x="{x}" y="{y}" fill="{color}" font-family="{font},sans-serif" '
            f'font-size="{size}" font-weight="{700 if bold else 400}"'
            f'{" text-anchor=\"middle\"" if mid else ""}>{escape(txt)}</text>')


def page(number, count, title, sub, payload, content_height, accent):
    h = content_height + 222
    art = [
        rect(0, 0, W, h, 28, "#110c2c"),
        rect(14, 14, 872, h - 28, 28, "#21143e", "#9064d8"),
        rect(26, 26, 848, h - 52, 22, "#281b4b", "#48316f"),
        rect(46, 48, 207, 39, 10, "#ea7ac3"),
        label(150, 76, "CIVIL 3D  /  LISP", 21, "#32143b", True, mid=True),
        rect(752, 48, 101, 39, 10, accent),
        label(802, 76, f"{number:02d}/{count:02d}", 22, "#241834", True, True, True),
        label(49, 145, title, 48, "#fff8ff", True),
        label(51, 187, sub, 26, "#d9c9ed"),
        *payload,
    ]
    return h, "\n".join(art)


def index_page(index, count):
    art = []
    y = 218
    for n, (filename, name) in enumerate(index):
        accent = ACCENTS[(n // 3) % len(ACCENTS)]
        art += [rect(46, y, 808, 66, 12, "#21173c", "#513c75"),
                rect(54, y + 8, 287, 50, 9, accent),
                label(71, y + 42, filename, 27, "#251634", True, True),
                label(360, y + 42, name.replace(" · найден в истории", ""), 26, "#f5eaff", True)]
        if "найден в истории" in name:
            art += [label(360, y + 60, "из истории, не в репозитории", 17, "#ffcf7c")]
        y += 74
    art += [label(50, y + 27, "Если команды нет: APPLOAD → файл → команда", 23, "#f6d8f1", True),
            label(50, y + 60, "LWDEEP, RZ и SRED загружай вручную", 22, "#cabbec")]
    return page(1, count, "ШПАРГАЛКА ПО ЛИСПАМ", "01  ·  Оглавление: имя файла → задача", art, y - 131, ACCENTS[0])


def command_page(cards, number, count, title, subtitle):
    accent = ACCENTS[(number - 1) % len(ACCENTS)]
    art = []
    y = 218
    for filename, title_file, rows in cards:
        art += [rect(45, y, 809, 76, 15, "#43316d", accent),
                label(62, y + 34, filename, 28, accent, True, True),
                label(62, y + 62, title_file, 23, "#f2e8ff")]
        y += 89
        for command, usage, desc in rows:
            lines = wrap(desc, 44)
            height = 104 + 34 * len(lines)
            tag_w = max(98, min(373, len(command) * 17 + 33))
            art += [rect(45, y, 809, height, 14, "#201637", "#57447d"),
                    rect(61, y + 13, tag_w, 40, 9, accent),
                    label(74, y + 42, command, 24, "#251631", True, True)]
            for j, line in enumerate(wrap(usage, 44)):
                art.append(label(64, y + 84 + 31*j, line, 26, "#fff7ff", True))
            yy = y + 118 + 31 * (len(wrap(usage, 44)) - 1)
            if yy + 34 * (len(lines) - 1) > y + height - 13:
                height += 34
                art[-(3+len(wrap(usage, 44)))] = rect(45, y, 809, height, 14, "#201637", "#57447d")
            art.extend(label(64, yy + 34*j, line, 26, "#e1d2f2") for j,line in enumerate(lines))
            y += height + 9
        y += 12
    return page(number, count, title, subtitle, art, y - 184, accent)


def svg(pages):
    h = sum(n for n, _ in pages)
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{h}" viewBox="0 0 {W} {h}" role="img" aria-label="Шпаргалка команд Civil 3D">']
    y = 0
    for height, art in pages:
        out += [f'<g transform="translate(0,{y})">', art, "</g>"]
        y += height
    return "\n".join(out + ["</svg>", ""])


def paginate(cards):
    hints = {
        "sv.lsp": ("СВАИ", "Вертикальные и наклонные"),
        "vo.lsp": ("ОТКЛОНЕНИЯ", "Высота, проектная линия и готовые стрелки"),
        "kg.lsp": ("КАРТОГРАММА", "Сетка, отметки, выемка и насыпь"),
        "vid.lsp": ("ЧЕРТЁЖ И ТЕСТЫ", "Выбор, оформление и контрольные отметки"),
        "markrect.dll": ("РАМКИ ПРАВОК", "Плагин .NET: красная исправить, зелёная готово"),
        "gc-update.lsp": ("ОБСЛУЖИВАНИЕ", "Установка, обновление и автозагрузка"),
    }
    out = []
    for card in cards:
        file = card[0].lower()
        if file in hints or not out:
            out.append((*hints.get(file, ("КОМАНДЫ", "Справочник Civil 3D")), []))
        out[-1][2].append(card)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--readme", type=Path, default=ROOT / "src/lisp/README.md")
    ap.add_argument("--output", type=Path, default=ROOT / "src/lisp/command-menu.svg")
    ap.add_argument("--pages-dir", type=Path)
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()
    index, cards = parse(args.readme.read_text(encoding="utf-8"))
    groups = paginate(cards)
    count = len(groups) + 1
    pages = [index_page(index, count)]
    pages += [command_page(group, i, count, title, sub) for i,(title,sub,group) in enumerate(groups, 2)]
    text = svg(pages)
    if args.check:
        if args.output.read_text(encoding="utf-8") != text:
            ap.exit(1, "Command menu is out of date\n")
    else:
        args.output.write_text(text, encoding="utf-8", newline="\n")
    if args.pages_dir:
        args.pages_dir.mkdir(parents=True, exist_ok=True)
        for i, p in enumerate(pages, 1):
            (args.pages_dir / f"menu-{i:02d}.svg").write_text(svg([p]), encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
