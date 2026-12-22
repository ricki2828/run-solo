#!/usr/bin/env python3
"""python3 tool/test_gen_icons.py : the validator, the arc maths and the frozen art."""
import contextlib
import hashlib
import io
import math
import os
import re
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_icons as g  # noqa: E402

ICONS = os.path.join(g.ROOT, "icons")
# The drawings Ricki approved on card b_94d114cc138d (22-Dec-2026). A change to one
# is shown to him before/after first; then its hash changes here.
FROZEN = {
    "run": "08014a0c9cbd575f",
    "strength": "ee11754092ea0919",
    "rest": "5e1a1c968d0cdc5e",
    "pace": "6308832b51decf63",
    "heart": "d6e13c8853e82716",
    "pr": "15e617e56b1570e2",
    "streak": "5f7fccca9fca216a",
    "check": "97ca31352ca20977",
    "home": "c8f8cc8aa0eab802",
    "history": "870cb47e625016cf",
    "progress": "5f8d474662dd66da",
    "settings": "48ea3ccbc420ad3d",
    "spot": "482223665ea8620e",
}
HEAD = '<svg viewBox="0 0 24 24" stroke-width="1.6">'
OK = '<path class="lane1" d="M4 4L20 4"/><path class="lane2" d="M4 7L20 7"/>'


def straights(ops):
    out, prev = [], None
    for op in ops:
        if op[0] == "L":
            out.append((prev, op[-2:]))
        prev = op[-2:]
    return out


def spacing(s, t):
    """Distance between two parallel straights that overlap, else None."""
    (ax, ay), (bx, by) = s
    (cx, cy), (dx, dy) = t
    n, m = math.hypot(bx - ax, by - ay), math.hypot(dx - cx, dy - cy)
    if n < 0.5 or m < 0.5:
        return None
    ux, uy = (bx - ax) / n, (by - ay) / n
    if abs(ux * (dy - cy) - uy * (dx - cx)) / m > 0.002:
        return None
    p, q = sorted(((cx - ax) * ux + (cy - ay) * uy, (dx - ax) * ux + (dy - ay) * uy))
    if min(q, n) - max(p, 0) < 0.3:
        return None
    return abs((cx - ax) * uy - (cy - ay) * ux)


class Codegen(unittest.TestCase):
    def one(self, body, head=HEAD, name="thing"):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, name + ".svg")
            with open(p, "w", encoding="utf-8") as f:
                f.write(head + body + "</svg>")
            return g.read_icon(p)

    def bad(self, body, why, **kw):
        with self.assertRaisesRegex(g.IconError, why):
            self.one(body, **kw)

    def test_accepts(self):
        self.assertEqual([p[0] for p in self.one(OK)["parts"]], ["lane1", "lane2"])

    def test_rejects(self):
        self.bad('<path class="lane1" d="M4 4C5 5 6 6 7 7"/>', "only absolute")
        self.bad('<path class="lane1" d="M4 4l3 3"/>', "only absolute")
        self.bad('<path class="lane1" d="M4 4L8 8 9 9"/>', "each written out")
        self.bad('<path class="lane1" d="M4 4A3 2 0 0 1 8 8"/>', "circular")
        self.bad('<path class="lane1" d="M4 4A1 1 0 0 1 12 12"/>', "cannot span")
        self.bad('<path class="lane1" d="M4 4A2 2 0 1 1 4 4"/>', "two halves")
        self.bad('<path class="lane1" d="M4 4L8"/>', "needs 2")
        self.bad('<path class="lane1" d="L4 4"/>', "start with M")
        self.bad('<path class="lane1" d="M4 4L8 8#"/>', "unreadable")
        self.bad('<path d="M4 4L8 8"/>', "want one of")
        self.bad('<path class="lane3" d="M4 4L8 8"/>', "want one of")
        self.bad('<path class="lane1 z2" d="M4 4L8 8"/>', "want one of")
        self.bad('<circle class="mark" cx="5" cy="5" r="2"/>', "only flat")
        self.bad('<path class="lane1" transform="scale(2)" d="M4 4L8 8"/>', "transform")
        self.bad("", "no paths")
        self.bad(OK, "stroke-width", head='<svg viewBox="0 0 24 24" stroke-width="2">')
        self.bad(OK, "viewBox", head="<svg>")
        self.bad(OK, "Dart name", name="switch")
        self.bad(OK, "Dart name", name="arrow-up")

    def test_padding_uses_the_true_arc_extreme(self):
        self.bad('<path class="lane1" d="M1.9 4L8 8"/>', "outside the padding")
        # Both ends are inside; the top of the bend is at y = 1.5.
        self.bad('<path class="lane1" d="M8 5.5A4 4 0 0 1 16 5.5"/>', "outside the padding")
        self.one('<path class="lane1" d="M8 6A4 4 0 0 1 16 6"/>')
        self.one('<path class="lane1" d="M8 5.5A4 4 0 0 0 16 5.5"/>')

    def test_arc_flags(self):
        # From (8,12) to (12,8) at r 4: centre (12,12) or (8,8).
        for large, sweep, centre, turn in (
            (0, 1, (12, 12), math.pi / 2),
            (1, 0, (12, 12), -1.5 * math.pi),
            (0, 0, (8, 8), -math.pi / 2),
            (1, 1, (8, 8), 1.5 * math.pi),
        ):
            c, r, _, t = g.arc_centre((8, 12), 4, large, sweep, (12, 8))
            self.assertAlmostEqual(c[0], centre[0])
            self.assertAlmostEqual(c[1], centre[1])
            self.assertAlmostEqual(t, turn)
            self.assertAlmostEqual(r, 4)

    def test_frozen_art(self):
        for name, want in FROZEN.items():
            with open(os.path.join(ICONS, name + ".svg"), encoding="utf-8") as f:
                ds = re.findall(r' d="([^"]+)"', f.read())
            got = hashlib.sha256("|".join(ds).encode()).hexdigest()[:16]
            self.assertEqual(got, want, f"{name} changed: show Ricki before/after first")

    def test_lane_spacing_of_the_approved_icons(self):
        for name in FROZEN:
            if name in ("spot", "pace", "history", "progress"):
                continue  # spot: own scale; dials: concentric bends; progress: one lane a bar
            parts = g.read_icon(os.path.join(ICONS, name + ".svg"))["parts"]
            outer = [s for k, _, o in parts if k == "lane1" for s in straights(o)]
            inner = [s for k, _, o in parts if k == "lane2" for s in straights(o)]
            gaps = [d for s in outer for t in inner if (d := spacing(s, t)) is not None]
            self.assertTrue(gaps, name)
            self.assertAlmostEqual(min(gaps), 3.0, delta=0.01, msg=name)

    def test_large_form(self):
        self.bad(OK, "without its plain one", name="close.lg")
        with tempfile.TemporaryDirectory() as d:
            for f in ("close.svg", "close.lg.svg"):
                with open(os.path.join(d, f), "w", encoding="utf-8") as out:
                    out.write(HEAD + OK + "</svg>")
            text = g.dart(g.read_dir(d))
            self.assertEqual(text.count("static const LaneIconData "), 1)
            self.assertIn("large: LaneIconData('close.lg',", text)

    def test_pause_stays_one_lane(self):
        with tempfile.TemporaryDirectory() as d:
            for f in ("pause.svg", "pause.lg.svg"):
                with open(os.path.join(d, f), "w", encoding="utf-8") as out:
                    out.write(HEAD + OK + "</svg>")
            self.assertEqual([i["large"] for i in g.read_dir(d)], [False])

    def test_one_lane_sign_and_marks(self):
        sign = self.one('<path class="lane1" d="M4 12L20 12"/>')
        self.assertEqual(len(sign["parts"]), 1)
        ring = '<path class="mark" d="M12 4A3 3 0 1 1 12 10A3 3 0 1 1 12 4"/>'
        tick = '<path class="mark" d="M12 14L12 16"/>'
        self.assertEqual([p[0] for p in self.one(ring + tick)["parts"]], ["mark", "mark"])

    def test_fill_is_closed(self):
        solid = self.one('<path class="fill" d="M5 5L19 5L19 19L5 5"/>')
        self.assertEqual([p[0] for p in solid["parts"]], ["fill"])
        self.bad('<path class="fill" d="M5 5L19 5L19 19"/>', "closed path")
        self.bad('<path class="fill" d="M5 5L19 5L5 5L5 6"/>', "closed path")

    def test_check_mode(self):
        with tempfile.TemporaryDirectory() as d, contextlib.redirect_stderr(io.StringIO()), \
                contextlib.redirect_stdout(io.StringIO()):
            out = os.path.join(d, "x.dart")
            self.assertEqual(g.main(["--src", ICONS, "--out", out, "--check"]), 1)
            self.assertEqual(g.main(["--src", ICONS, "--out", out]), 0)
            self.assertEqual(g.main(["--src", ICONS, "--out", out, "--check"]), 0)
            with open(out, "a", encoding="utf-8") as f:
                f.write("//\n")
            self.assertEqual(g.main(["--src", ICONS, "--out", out, "--check"]), 1)


if __name__ == "__main__":
    unittest.main()
