#!/usr/bin/env python3
"""Lanes icon codegen: icons/*.svg (the masters) -> lib/src/icons.g.dart.

  python3 tool/gen_icons.py                 write icons.g.dart from icons/
  python3 tool/gen_icons.py --src DIR       read another SVG directory
  python3 tool/gen_icons.py --check         exit 1 if icons.g.dart is stale

A master is one <svg> with a viewBox and flat <path> elements. Each path is
classed lane1 (outer lane), lane2 (inner lane, takes the accent) or mark (ring,
dot, tick) or fill (a solid shape: a closed path, painted inside, with no
stroke), in the order the parts draw on; a spot drawing may add z1..z5 (that
zone's colour). Path data is absolute M, L and circular A only. An icon has
viewBox 0 0 24 24; any other viewBox is a spot drawing. NAME.lg.svg is
a sign's two-lane form for 48 px and up: it goes inside LaneIcons.NAME. Pure stdlib.
"""
import argparse
import math
import os
import re
import sys
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KINDS = ("lane1", "lane2", "mark", "fill")
ICON_BOX = (0.0, 0.0, 24.0, 24.0)
ICON_STROKE = 1.6
PAD = 2.0
EPS = 0.002  # masters are rounded to 3 decimals
TOKEN = re.compile(r"[A-Za-z]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")
ARITY = {"M": 2, "L": 2, "A": 7}
# Dart reserved words, and names the generated class uses itself.
TAKEN = set(
    "assert break case catch class const continue default do else enum extends "
    "false final finally for if in is new null rethrow return super switch this "
    "throw true try var void while with values spots hashCode runtimeType "
    "toString noSuchMethod".split()
)


class IconError(Exception):
    pass


def parse_path(d):
    """[('M', x, y), ('L', x, y), ('A', r, large, sweep, x, y)]"""
    rest = TOKEN.sub("", d)
    if rest.strip(" ,\t\r\n"):
        raise IconError(f"unreadable path data {rest.strip()[:20]!r}")
    toks = TOKEN.findall(d)
    ops, i = [], 0
    while i < len(toks):
        cmd = toks[i]
        if cmd not in ARITY:
            raise IconError(f"command {cmd!r}: only absolute M, L and A, each written out")
        args = toks[i + 1 : i + 1 + ARITY[cmd]]
        if len(args) < ARITY[cmd] or any(a.isalpha() for a in args):
            raise IconError(f"{cmd} needs {ARITY[cmd]} numbers")
        i += 1 + ARITY[cmd]
        if cmd == "A":
            rx, ry, rot = float(args[0]), float(args[1]), float(args[2])
            if rx != ry or rot != 0 or rx <= 0:
                raise IconError("A must be circular (rx = ry > 0, rotation 0)")
            if args[3] not in "01" or args[4] not in "01":
                raise IconError("A flags must be 0 or 1")
            ops.append(("A", rx, int(args[3]), int(args[4]), float(args[5]), float(args[6])))
        else:
            ops.append((cmd, float(args[0]), float(args[1])))
    if not ops or ops[0][0] != "M":
        raise IconError("path must start with M")
    prev = None
    for op in ops:
        if op[0] == "A":
            chord = math.hypot(op[4] - prev[0], op[5] - prev[1])
            if chord > 2 * op[1] + 2 * EPS:
                raise IconError(f"arc radius {op[1]} cannot span {chord:.3f}")
            if chord < 1e-6:
                raise IconError("arc starts and ends at one point: draw a ring as two halves")
        prev = op[-2:]
    return ops


def arc_centre(p0, r, large, sweep, p1):
    """Centre, start angle and signed sweep (radians, y down) of an SVG arc."""
    mx, my = (p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    chord = math.hypot(dx, dy)
    r = max(r, chord / 2)  # what SVG and Skia both do when rounding leaves it short
    h = math.sqrt(max(0.0, r * r - chord * chord / 4))
    side = 1 if large != sweep else -1
    cx, cy = mx - side * h * dy / chord, my + side * h * dx / chord
    a0 = math.atan2(p0[1] - cy, p0[0] - cx)
    a1 = math.atan2(p1[1] - cy, p1[0] - cx)
    turn = a1 - a0
    if sweep and turn < 0:
        turn += 2 * math.pi
    if not sweep and turn > 0:
        turn -= 2 * math.pi
    return (cx, cy), r, a0, turn


def bounds(ops):
    """Centreline bounds, with the true extremes of each arc."""
    xs, ys, prev = [], [], None
    for op in ops:
        end = op[-2:]
        xs.append(end[0])
        ys.append(end[1])
        if op[0] == "A":
            (cx, cy), r, a0, turn = arc_centre(prev, op[1], op[2], op[3], end)
            lo, hi = min(a0, a0 + turn), max(a0, a0 + turn)
            k = math.ceil(lo / (math.pi / 2))
            while k * math.pi / 2 <= hi:
                xs.append(cx + r * math.cos(k * math.pi / 2))
                ys.append(cy + r * math.sin(k * math.pi / 2))
                k += 1
        prev = end
    return min(xs), min(ys), max(xs), max(ys)


def read_icon(path):
    name = os.path.splitext(os.path.basename(path))[0]
    large = name.endswith(".lg")
    if large:
        name = name[: -len(".lg")]
        if not os.path.exists(path[: -len(".lg.svg")] + ".svg"):
            raise IconError("a large form without its plain one")
    if not re.fullmatch(r"[a-z][A-Za-z0-9]*", name) or name in TAKEN:
        raise IconError(f"file name {name!r} is not usable as a Dart name (lowerCamelCase)")
    svg = ET.parse(path).getroot()
    if svg.tag.split("}")[-1] != "svg":
        raise IconError("root element is not <svg>")
    box = tuple(float(v) for v in svg.get("viewBox", "").replace(",", " ").split())
    if len(box) != 4 or box[2] <= 0 or box[3] <= 0:
        raise IconError("viewBox missing or wrong")
    icon = box == ICON_BOX
    stroke = float(svg.get("stroke-width", ICON_STROKE))
    if icon and stroke != ICON_STROKE:
        raise IconError(f"stroke-width must be {ICON_STROKE}")
    pad = PAD if icon else stroke / 2
    limit = (box[0] + pad, box[1] + pad, box[0] + box[2] - pad, box[1] + box[3] - pad)
    parts = []
    for el in svg:
        tag = el.tag.split("}")[-1] if isinstance(el.tag, str) else "comment"
        if tag in ("comment", "title", "desc"):
            continue
        if tag != "path":
            raise IconError(f"<{tag}> found: only flat <path> elements")
        for bad in ("transform", "style", "stroke-width", "stroke", "fill"):
            if el.get(bad) is not None:
                raise IconError(f"{bad} on a path: the kit draws every part the same way")
        classes = el.get("class", "").split()
        kinds = [c for c in classes if c in KINDS]
        zones = [c for c in classes if re.fullmatch(r"z[1-5]", c)]
        extra = [c for c in classes if c not in kinds and c not in zones and c != "lane"]
        if len(kinds) != 1 or extra or len(zones) > 1 or (zones and icon):
            raise IconError(f"class {el.get('class')!r}: want one of {', '.join(KINDS)}")
        ops = parse_path(el.get("d", ""))
        if kinds[0] == "fill" and (len(ops) < 3 or math.dist(ops[0][-2:], ops[-1][-2:]) > EPS):
            raise IconError("a fill must be a closed path: end it where it starts")
        b = bounds(ops)
        # The centreline stays inside the padding; half the stroke may lie in it.
        if (b[0] < limit[0] - EPS or b[1] < limit[1] - EPS
                or b[2] > limit[2] + EPS or b[3] > limit[3] + EPS):
            raise IconError(
                "outside the padding: " + " ".join(f"{v:.3f}" for v in b)
                + " not within " + " ".join(f"{v:g}" for v in limit))
        parts.append((kinds[0], int(zones[0][1]) if zones else 0, ops))
    if not parts:
        raise IconError("no paths")
    return {"name": name, "box": box, "stroke": stroke, "parts": parts, "icon": icon, "large": large}


# Signs drawn in one lane at every size: two-lane pause bars read as four bars.
ONE_LANE = {"pause"}


def read_dir(src):
    skip = {f"{name}.lg.svg" for name in ONE_LANE}
    files = sorted(f for f in os.listdir(src) if f.endswith(".svg") and f not in skip)
    if not files:
        raise IconError(f"no .svg files in {src}")
    icons, errors = [], []
    for f in files:
        try:
            icon = read_icon(os.path.join(src, f))
            if icon["large"] and not icon["icon"]:
                raise IconError("a spot drawing has no large form")
            icons.append(icon)
        except (IconError, ET.ParseError, ValueError) as e:
            errors.append(f"{f}: {e}")
    if errors:
        raise IconError("\n".join(errors))
    return icons


def num(v):
    s = f"{v:.3f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def op_code(op):
    # 0 x y = moveTo, 1 x y = lineTo, 2 r large clockwise x y = arcToPoint
    if op[0] == "A":
        return ["2", num(op[1]), str(op[2]), str(op[3]), num(op[4]), num(op[5])]
    return [{"M": "0", "L": "1"}[op[0]], num(op[1]), num(op[2])]


def dart_parts(ic, pad):
    out = [f"{pad}parts: ["]
    for kind, zone, ops in ic["parts"]:
        z = f", zone: {zone}" if zone else ""
        code = ", ".join(c for op in ops for c in op_code(op))
        out.append(f"{pad}  IconPart(IconPartKind.{kind}, [{code}]{z}),")
    return out + [f"{pad}],"]


def dart(drawings):
    large = {ic["name"]: ic for ic in drawings if ic["large"]}
    icons = [ic for ic in drawings if not ic["large"]]
    out = [
        "// GENERATED by tool/gen_icons.py from icons/*.svg. Do not edit.",
        "// dart format off",
        "import 'icon_data.dart';",
        "",
        "/// The Lanes icons. [values] are on the 24-unit grid; [spots] are the larger",
        "/// drawings, each with a view box of its own.",
        "abstract final class LaneIcons {",
    ]
    for ic in icons:
        x, y, w, h = (num(v) for v in ic["box"])
        out.append(f"  static const LaneIconData {ic['name']} = LaneIconData(")
        out.append(f"    '{ic['name']}',")
        if not ic["icon"]:
            out.append(f"    left: {x}, top: {y}, width: {w}, height: {h}, stroke: {num(ic['stroke'])},")
        out += dart_parts(ic, "    ")
        if ic["name"] in large:
            out.append(f"    large: LaneIconData('{ic['name']}.lg',")
            out += dart_parts(large[ic["name"]], "      ")
            out.append("    ),")
        out += ["  );", ""]
    for field, want in (("values", True), ("spots", False)):
        out.append(f"  static const List<LaneIconData> {field} = [")
        out += [f"    {ic['name']}," for ic in icons if ic["icon"] is want]
        out += ["  ];"] + ([""] if want else [])
    out.append("}")
    return "\n".join(out) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description="Lanes icon codegen")
    ap.add_argument("--src", default=os.path.join(ROOT, "icons"))
    ap.add_argument("--out", default=os.path.join(ROOT, "lib", "src", "icons.g.dart"))
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args(argv)
    try:
        icons = read_dir(a.src)
    except (IconError, OSError) as e:
        print(e, file=sys.stderr)
        return 1
    text = dart(icons)
    if a.check:
        old = ""
        if os.path.exists(a.out):
            with open(a.out, encoding="utf-8") as f:
                old = f.read()
        if old != text:
            print(f"{a.out} is stale: run python3 tool/gen_icons.py and commit", file=sys.stderr)
            return 1
        print(f"icons.g.dart is current ({len(icons)} drawings)")
        return 0
    with open(a.out, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"wrote {len(icons)} drawings to {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
