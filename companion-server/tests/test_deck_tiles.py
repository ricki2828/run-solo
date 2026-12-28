"""GET /v1/overlay/tiles. Invented figures only. deck_face_cases.json is written from the plug-in and shared with its tests."""
import json
from datetime import date, timedelta
from pathlib import Path

import pytest

from companion import db, deck_tiles as dt
from tests.test_deck_fitness import auth, dc, oc, today_of, vital_item  # noqa: F401

CASES = json.loads((Path(__file__).parent / "fixtures/deck_face_cases.json").read_text())


@pytest.mark.parametrize("c", CASES, ids=lambda c: f"{c['metric']}-{c['value']}")
def test_same_figure_and_colour_as_the_deck(c):
    assert dt.big(c["metric"], c["value"]) == c["big"].removesuffix(" kg")
    assert dt.colour(c["metric"], c) == c["face"]


def test_every_tile_metric_has_cases():
    assert {c["metric"] for c in CASES} == {row[0] for row in dt.LAYOUT}


def test_line():
    t = date(2030, 5, 30)
    p = lambda n, v: [(t - timedelta(days=n)).isoformat(), v]  # noqa: E731
    assert dt.line("recovery", [p(3, 50), p(1, 60)], t, 60) == []
    got = dt.line("recovery", [p(70, 1), p(40, 40), p(29, 80), p(20, 60), p(0, 60)], t, 60)
    assert got == [[[0.0, 0.0]], [[0.275, 1.0], [0.5, 0.5]], [[1.0, 0.5]]]
    assert dt.line("x4_pace_s", [p(20, 260), p(10, 250), p(0, 240)], t, 90) == [[[0.0, 0.0], [0.5, 0.5], [1.0, 1.0]]]   # faster is up
    flat = dt.line("recovery", [p(2, 50), p(1, 50), p(0, 50)], t, 60)
    assert [y for _, y in flat[0]] == [0.5, 0.5, 0.5]


def get(dc, tok=None):  # noqa: F811
    return dc.get("/v1/overlay/tiles", headers=auth(tok or dc.hub))


def test_route(dc):  # noqa: F811
    t = today_of(dc)
    r = get(dc)
    assert r.status_code == 200 and r.headers["cache-control"] == "no-store"
    empty = r.json()
    assert [x["key"] for x in empty["tiles"]] == [row[0] for row in dt.LAYOUT]
    assert {(x["big"], x["colour"], x["as_of"]) for x in empty["tiles"]} == {("?", "dark", None)}
    items = [vital_item(t - timedelta(days=n), "recovery", 60.0 + n) for n in range(5)] + [
        vital_item(t, "strain", 9.0, low=7.6, high=11.4), vital_item(t - timedelta(days=9), "body_fat_pct", 17.5)]
    assert dc.post("/v1/overlay/vitals", json={"items": items}, headers=auth(dc.hub)).status_code == 200
    j = get(dc).json()
    by = {x["key"]: x for x in j["tiles"]}
    assert (j["v"], j["day"]) == (1, t.isoformat()) and abs(j["made_at"]) > 1_000_000_000
    assert by["recovery"] == {"key": "recovery", "title": "Recovery", "app": "health", "big": "60%", "colour": "amber", "as_of": t.isoformat(),
                              "words": "today", "with_day": False, "day_only": True, "line": by["recovery"]["line"]}
    assert len(by["recovery"]["line"][0]) == 5
    assert (by["strain"]["words"], by["strain"]["colour"]) == ("target 8-11", "green")
    assert (by["body_fat_pct"]["big"], by["body_fat_pct"]["with_day"], by["body_fat_pct"]["as_of"]) == ("17.5%", True, (t - timedelta(days=9)).isoformat())
    assert len(json.dumps(j)) < 20_000


def test_who_may_read(dc):  # noqa: F811
    assert dc.get("/v1/overlay/tiles").status_code == 401
    assert get(dc, dc.gym).status_code == 404 and get(dc, dc.token).status_code == 404
    object.__setattr__(dc.svc.s, "deck_fitness", False)
    assert get(dc).status_code == 404


def test_own_limit(dc):  # noqa: F811
    codes = [get(dc).status_code for _ in range(400)]
    assert codes[0] == 200 and codes[-1] == 429
    assert dc.get("/v1/overlay", headers=auth(dc.hub)).status_code == 200       # the hub's own calls are not spent
