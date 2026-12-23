#!/usr/bin/env python3
# Drives this repository's chart script against a fake status file.
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import pytest

pytest.importorskip("PIL")  # the chart script draws with Pillow; the pre-commit hook supplies it

ROOT = Path(__file__).resolve().parent.parent


def token(name):
    """A colour token from the shipped web/theme.css, as the still uses it."""
    import re
    css = (ROOT / "web" / "theme.css").read_text(encoding="utf-8")
    h = re.search(r"--" + name + r"\s*:\s*#([0-9a-fA-F]{6})", css).group(1)
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))
SCRIPT = ROOT / "scripts" / "map-chart.py"


def run(tmp, now, players, **env):
    control = tmp / "control"
    control.mkdir(exist_ok=True)
    (control / "status.json").write_text(json.dumps({
        "ts": now, "players": players, "bases": json.loads(env.pop("BASES", "{}")), "lifepods": [{"x": 100000, "y": 200000}]}))
    full = dict(os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"),
                MAP_PAGE=str(ROOT / "web" / "map.html"), SN2_NOW=str(now), HOST_NAME="Host", WEB_MAP="true", **env)
    subprocess.run([sys.executable, str(SCRIPT)], check=True, env=full)
    return tmp / "public" / "map.json"


def test_an_admins_map_page_in_the_data_volume_is_used_and_map_page_overrides_it() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        (tmp / "templates").mkdir()
        (tmp / "templates" / "map.html").write_text("<html><title>{{WORLD}} mine</title></html>")
        env = dict(os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(tmp / "control"), PUBLIC_DIR=str(tmp / "public"),
                   SN2_NOW="1000", HOST_NAME="Host", WEB_MAP="true", WORLD_NAME="Deep")
        env.pop("MAP_PAGE", None)
        (tmp / "control").mkdir()
        (tmp / "control" / "status.json").write_text(json.dumps({"ts": 1000, "players": [], "bases": {}, "lifepods": []}))
        subprocess.run([sys.executable, str(SCRIPT)], check=True, env=env)
        assert "Deep mine" in (tmp / "public" / "map.html").read_text()
        subprocess.run([sys.executable, str(SCRIPT)], check=True, env=dict(env, MAP_PAGE=str(ROOT / "web" / "map.html")))
        assert "Deep mine" not in (tmp / "public" / "map.html").read_text()


def test_a_picture_over_the_size_cap_is_left_out_like_a_missing_tile() -> None:
    import importlib.util
    from unittest import mock
    spec = importlib.util.spec_from_file_location("map_chart", SCRIPT)
    chart = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(chart)

    class Big:
        def read(self, n=-1): return b"x" * (n if n > 0 else chart.MAX_PICTURE_BYTES + 1)
        def __enter__(self): return self
        def __exit__(self, *a): return False
    with tempfile.TemporaryDirectory() as d, mock.patch.object(chart, "_OPEN", return_value=Big()):
        assert chart.fetch("https://tiles.example/0/0/0.png", Path(d)) is None
        cached = list(Path(d).iterdir())
        assert len(cached) == 1 and cached[0].stat().st_size == 0


def test_each_player_shows_where_they_were_after_the_delay_and_never_now() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        alice = {"name": "Alice", "x": 123456, "y": -7000, "depth_m": 90}
        published = run(tmp, 1000, [alice, {"name": "Host", "x": 1, "y": 1}])
        assert json.loads(published.read_text())["divers"] == []  # now is never published
        moved = json.loads(run(tmp, 1900, [dict(alice, x=500000)], SHOW_PLAYER_NAMES="true", MAP_PLAYER_NAMES="true").read_text())
        assert moved["divers"] == [{"name": "Alice", "x": 1235, "y": -70, "depth": 90, "online": True, "left_minutes": None}]
        assert moved["explored"] == [[1200, -100]]  # her first square clears from the fog; the host never does
        assert moved["lifepods"] == [[1000, 2000]] and "bases" not in moved  # a base actor's position is not a base
        left = json.loads(run(tmp, 1900 + 1200, [], SHOW_PLAYER_NAMES="false", MAP_PLAYER_NAMES="true").read_text())
        assert [(p["name"], p["x"], p["online"], p["left_minutes"]) for p in left["divers"]] == [("Player 1", 5000, False, 20)]
        assert "Alice" not in published.read_text()
        assert json.loads(run(tmp, 1900 + 900 + 3600 + 60, []).read_text())["divers"] == []  # an hour after they left


def test_the_map_numbers_players_unless_map_player_names_is_true() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        bob = {"name": "Bob", "x": 1000, "y": 1000, "depth_m": 5}
        run(tmp, 1000, [bob])
        shown = run(tmp, 1900, [bob]).read_text()
        assert [p["name"] for p in json.loads(shown)["divers"]] == ["Player 1"] and "Bob" not in shown
        named = json.loads(run(tmp, 1960, [bob], SHOW_PLAYER_NAMES="true", MAP_PLAYER_NAMES="true").read_text())
        assert [p["name"] for p in named["divers"]] == ["Bob"]


def test_without_a_background_the_still_shows_markers_far_from_the_centre() -> None:
    # The view once clamped to a guessed +-2.5 km world, so a lifepod 4 km out was off the picture.
    from PIL import Image
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        control = tmp / "control"
        control.mkdir()
        (control / "status.json").write_text(json.dumps({"ts": 1000, "players": [], "bases": {},
                                                         "lifepods": [{"x": -337190, "y": 433407}]}))
        env = dict(os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"),
                   MAP_PAGE=str(ROOT / "web" / "map.html"), SN2_NOW="1000", HOST_NAME="Host", WEB_MAP="true",
                   MAP_DELAY_MINUTES="0")
        subprocess.run([sys.executable, str(SCRIPT)], check=True, env=env)
        still = Image.open(tmp / "public" / "map.png").convert("RGB")
        assert token("life") in {still.getpixel((x, y)) for x in range(still.width) for y in range(still.height)}
        assert (tmp / "public" / "theme.css").is_file()


def test_the_still_is_wide_enough_for_every_explored_square() -> None:
    import importlib.util
    spec = importlib.util.spec_from_file_location("map_chart", SCRIPT)
    chart = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(chart)
    world = [-4000, -4000, 4000, 4000]
    page = {"lifepods": [[0, 0]], "signals": [], "cell_m": 50, "explored": [[0, 0], [1500, -900]]}
    left, top, right, bottom = chart.focus(page, world)
    assert left <= 0 and right >= 1550 and top <= -900 and bottom >= 50
    page["explored"] = None  # players kept off the map: only the lifepod to go by
    left, top, right, bottom = chart.focus(page, world)
    assert right - left == chart.FOCUS_MIN_M


def test_signals_show_after_the_delay_and_can_be_kept_off() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        control = tmp / "control"
        control.mkdir()

        def at(now, **env):
            (control / "status.json").write_text(json.dumps({"ts": now, "players": [], "bases": {}, "lifepods": [],
                                                             "signals": [{"name": "Base <b>", "x": -341125, "y": 392321, "tracked": False},
                                                                         {"name": "Tadpole", "x": -338747, "y": 390013, "tracked": True}]}))
            full = dict(os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"),
                        MAP_PAGE=str(ROOT / "web" / "map.html"), SN2_NOW=str(now), HOST_NAME="Host", WEB_MAP="true", **env)
            subprocess.run([sys.executable, str(SCRIPT)], check=True, env=full)
            return json.loads((tmp / "public" / "map.json").read_text())

        assert at(1000, MAP_VEHICLES="true")["signals"] == []
        assert at(1000 + 15 * 60, MAP_VEHICLES="true")["signals"] == [[-3411, 3923, "Base <b>"], [-3387, 3900, "Tadpole"]]
        # Player positions kept off the map keep off what follows them too.
        assert at(1000 + 16 * 60, MAP_VEHICLES="true", MAP_PLAYERS="false")["signals"] == [[-3411, 3923, "Base <b>"]]
        assert at(1000 + 17 * 60, MAP_VEHICLES="true", MAP_SIGNALS="false")["signals"] == []
        # Unless asked for, a vehicle's signal is not on the map, and the one kept from before is dropped.
        assert at(1000 + 18 * 60)["signals"] == [[-3411, 3923, "Base <b>"]]
        assert sorted(json.loads(next(tmp.glob("map-chart-*.json")).read_text())["signals"]) == ["-3411,3923,Base <b>"]


def test_players_can_be_kept_off_the_map() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        alice = {"name": "Alice", "x": 500, "y": 500, "depth_m": 10}
        run(tmp, 1000, [alice], MAP_DELAY_MINUTES="0")
        shown = json.loads(run(tmp, 1001, [alice], MAP_DELAY_MINUTES="0").read_text())
        assert shown["divers"] and shown["explored"]
        hidden = json.loads(run(tmp, 1002, [alice], MAP_DELAY_MINUTES="0", MAP_PLAYERS="false").read_text())
        assert hidden["divers"] == [] and hidden["explored"] is None
        assert "Alice" not in (tmp / "public" / "map.json").read_text()


def test_a_map_picture_comes_over_https_only() -> None:
    import importlib.util
    spec = importlib.util.spec_from_file_location("map_chart", SCRIPT)
    chart = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(chart)
    with tempfile.TemporaryDirectory() as d:
        secret = Path(d) / "secret.png"
        secret.write_bytes(b"not for the map")
        for url in (secret.as_uri(), "http://tiles.example/0/0/0.png", "ftp://tiles.example/x.png"):
            assert chart.fetch(url, Path(d)) is None
        assert len(list(Path(d).iterdir())) == 1  # nothing fetched or cached
    import urllib.request
    req = urllib.request.Request("https://tiles.example/0/0/0.png")
    stay = chart._HttpsOnly()
    assert stay.redirect_request(req, None, 302, "Found", {}, "http://tiles.example/0/0/0.png") is None
    assert stay.redirect_request(req, None, 302, "Found", {}, "https://cdn.example/0.png") is not None


def test_the_map_file_gives_each_game_branch_its_own_background() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        (tmp / "chart.png").write_bytes(b"picture")
        tiles = "https://tiles.example/{z}/{y}/{x}.webp"
        (tmp / "map-background.json").write_text(json.dumps({
            "public": {"url": tiles, "bounds": [0, 100, 200, 300]},
            "experimental": {"url": "chart.png", "bounds": [0, 100, 200, 300], "max_zoom": 4},
            "broken": {"url": tiles}}))
        one = json.loads(run(tmp, 1000, [], STEAM_BRANCH="public").read_text())["background"]
        assert one == {"url": tiles, "tiles": True, "max_zoom": 8, "bounds": [0, 1, 2, 3]}
        two = json.loads(run(tmp, 1000, [], STEAM_BRANCH="experimental").read_text())["background"]
        assert two["url"] == "map-background-0.png" and not two["tiles"] and two["max_zoom"] == 4
        assert (tmp / "public" / "map-background-0.png").read_bytes() == b"picture"
        assert json.loads(run(tmp, 1000, [], STEAM_BRANCH="broken").read_text())["background"] is None
        assert json.loads(run(tmp, 1000, [], STEAM_BRANCH="other").read_text())["background"] is None


def test_a_new_save_starts_its_own_chart_and_a_new_lifepod_waits() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        control = tmp / "control"
        control.mkdir()
        env = dict(os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"),
                   MAP_PAGE=str(ROOT / "web" / "map.html"), WEB_MAP="true", HOST_NAME="Host", MAP_DELAY_MINUTES="0")
        for save, now in (("One", 1000), ("Two", 1001)):
            (control / "status.json").write_text(json.dumps({"ts": now, "save": save, "branch": "public", "players": [
                {"name": "A", "x": 5000 if save == "One" else 50000, "y": 0, "depth_m": 1}]}))
            subprocess.run([sys.executable, str(SCRIPT)], check=True, env=dict(env, SN2_NOW=str(now)))
        assert [p["x"] for p in json.loads((tmp / "public" / "map.json").read_text())["divers"]] == [500]  # save One's isn't here
        env["MAP_DELAY_MINUTES"] = "15"
        (control / "status.json").write_text(json.dumps({"ts": 2000, "save": "Two", "branch": "public",
                                                         "lifepods": [{"x": 700, "y": 800}]}))
        subprocess.run([sys.executable, str(SCRIPT)], check=True, env=dict(env, SN2_NOW="2000"))
        assert json.loads((tmp / "public" / "map.json").read_text())["lifepods"] == []


def test_the_page_carries_link_preview_tags_and_a_still_is_drawn_without_a_background() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        alice = {"name": "Alice", "x": 123456, "y": -7000, "z": -9000, "depth_m": 90}
        run(tmp, 1000, [alice], WORLD_NAME="Deep Blue", MAP_PUBLIC_URL="https://play.example", MAP_DELAY_MINUTES="0")
        page = (tmp / "public" / "map.html").read_text(encoding="utf-8")
        assert '<meta property="og:title" content="Deep Blue map">' in page
        assert '<meta property="og:image" content="https://play.example/map.png">' in page
        assert "{{" not in page
        png = (tmp / "public" / "map.png").read_bytes()
        assert png[:8] == b"\x89PNG\r\n\x1a\n"
        before = (tmp / "public" / "map.png").stat().st_mtime_ns
        run(tmp, 1001, [], WORLD_NAME="Deep Blue", MAP_DELAY_MINUTES="0")
        assert (tmp / "public" / "map.png").stat().st_mtime_ns == before  # nothing changed, not redrawn


def test_a_branch_can_lay_several_pictures_side_by_side() -> None:
    from PIL import Image
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        for n, colour in (("west", (200, 50, 50)), ("east", (50, 200, 50))):
            Image.new("RGB", (64, 64), colour).save(tmp / f"{n}.png")
        (tmp / "map-background.json").write_text(json.dumps({"public": [
            {"url": "west.png", "bounds": [0, 0, 100000, 100000]},
            {"url": "east.png", "bounds": [100000, 0, 200000, 100000]}]}))
        data = json.loads(run(tmp, 1000, [], STEAM_BRANCH="public").read_text())
        assert [g["url"] for g in data["backgrounds"]] == ["map-background-0.png", "map-background-1.png"]
        assert data["background"]["bounds"] == [0, 0, 1000, 1000] and len(data["still"]) == 16
        assert Image.open(tmp / "public" / "map.png").size[0] == 1200
        # The still shows only what someone visited: one spot in each picture, the rest under fog.
        import importlib.util
        spec = importlib.util.spec_from_file_location("map_chart", SCRIPT)
        chart = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(chart)
        page = {"cell_m": 50, "explored": [[475, 475], [1475, 475]], "bases": [], "lifepods": []}
        still = Image.open(__import__("io").BytesIO(chart.still(page, data["backgrounds"], tmp / "public", tmp)))
        assert still.getpixel((300, 300))[:3] == (200, 50, 50) and still.getpixel((900, 300))[:3] == (50, 200, 50)
        assert still.getpixel((300, 30))[:3] == token("ink") and still.getpixel((600, 300))[:3] == token("ink")


def test_turning_the_map_off_withdraws_the_page_and_a_stale_status_charts_nothing() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        published = run(tmp, 1000, [])
        assert (tmp / "public" / "map.html").exists()
        control = tmp / "control"
        (control / "status.json").write_text(json.dumps({"ts": 1, "players": [{"name": "A", "x": 5, "y": 5}]}))
        env = dict(os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"),
                   MAP_PAGE=str(ROOT / "web" / "map.html"), SN2_NOW="1000000", WEB_MAP="true", MAP_DELAY_MINUTES="0")
        subprocess.run([sys.executable, str(SCRIPT)], check=True, env=env)
        assert json.loads(published.read_text())["divers"] == []
        env["WEB_MAP"] = "false"
        subprocess.run([sys.executable, str(SCRIPT)], check=True, env=env)
        assert not published.exists() and not (tmp / "public" / "map.html").exists()
        assert not (tmp / "public" / "map.png").exists()


def test_the_page_is_told_how_often_to_check_and_never_under_ten_seconds() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        assert json.loads(run(tmp, 1000, []).read_text())["refresh_seconds"] == 60
        assert json.loads(run(tmp, 1001, [], MAP_REFRESH_SECONDS="30").read_text())["refresh_seconds"] == 30
        assert json.loads(run(tmp, 1002, [], MAP_REFRESH_SECONDS="1").read_text())["refresh_seconds"] == 10
        assert json.loads(run(tmp, 1003, [], MAP_REFRESH_SECONDS="soon").read_text())["refresh_seconds"] == 60


def test_the_fog_clears_along_a_route_between_readings_but_not_across_a_teleport() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        bob = {"name": "Bob", "x": 100000, "y": 0, "depth_m": 10}
        run(tmp, 1000, [bob])
        run(tmp, 1060, [dict(bob, x=140000)])  # 400 m east a minute later: a swim or a ride
        run(tmp, 1120, [dict(bob, x=140000, y=500000)])  # 5 km in a minute: a teleport
        explored = json.loads(run(tmp, 1120 + 900, []).read_text())["explored"]
        assert [[x, 0] for x in range(1000, 1401, 50)] == [c for c in explored if c[1] == 0]
        assert [c for c in explored if c[1] != 0] == [[1400, 5000]]  # the far end only, no line to it


def test_a_reading_at_the_worlds_origin_clears_nothing() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        run(tmp, 1000, [{"name": "Cy", "x": 0, "y": 0, "depth_m": 0}])  # no body yet
        run(tmp, 1060, [{"name": "Cy", "x": 40000, "y": 0, "depth_m": 0}])
        assert json.loads(run(tmp, 1060 + 900, []).read_text())["explored"] == [[400, 0]]


def test_squares_the_host_mod_batched_between_writes_clear_too() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        control = tmp / "control"
        control.mkdir()
        def write(now, visited, cell_m):
            (control / "status.json").write_text(json.dumps({"ts": now, "players": [], "lifepods": [], "visited": visited, "visited_cell_m": cell_m}))
            full = dict(os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"),
                        MAP_PAGE=str(ROOT / "web" / "map.html"), SN2_NOW=str(now), HOST_NAME="Host", WEB_MAP="true")
            subprocess.run([sys.executable, str(SCRIPT)], check=True, env=full)
            return json.loads((tmp / "public" / "map.json").read_text())["explored"]
        write(1000, ["2,-1", "3,-1", "../x", 7], 50)
        write(1030, ["9,9"], 25)  # another square size: not this map's squares
        assert write(1000 + 900, [], 50) == [[100, -50], [150, -50]]


def test_with_players_off_the_chart_keeps_no_positions_or_squares_and_drops_old_ones() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        alice = {"name": "Alice", "x": 500000, "y": 500000, "depth_m": 10}
        run(tmp, 1000, [alice])
        store = next(tmp.glob("map-chart-*.json"))
        assert "Alice" in store.read_text()
        run(tmp, 1060, [alice], MAP_PLAYERS="false")
        kept = json.loads(store.read_text())
        assert "Alice" not in store.read_text() and "divers" not in kept and "cells" not in kept
        control = tmp / "control"
        (control / "status.json").write_text(json.dumps({"ts": 1120, "players": [alice], "visited": ["7,7"], "visited_cell_m": 50}))
        subprocess.run([sys.executable, str(SCRIPT)], check=True, env=dict(
            os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"), MAP_PAGE=str(ROOT / "web" / "map.html"),
            SN2_NOW="1120", HOST_NAME="Host", WEB_MAP="true", MAP_PLAYERS="false"))
        kept = json.loads(store.read_text())
        assert "divers" not in kept and "cells" not in kept
        # Turned back on, nothing from the time it was off comes out.
        assert json.loads(run(tmp, 1120 + 900, [], MAP_PLAYERS="true").read_text())["explored"] == []


def test_a_moving_signal_leaves_no_old_spots_in_the_chart_after_an_hour() -> None:
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d)
        control = tmp / "control"
        control.mkdir()

        def at(now, x):
            (control / "status.json").write_text(json.dumps({"ts": now, "players": [], "lifepods": [], "signals": [
                {"name": "Tadpole", "x": x, "y": 0, "tracked": True}, {"name": "Base", "x": 0, "y": 0, "tracked": False}]}))
            subprocess.run([sys.executable, str(SCRIPT)], check=True, env=dict(
                os.environ, DATA_DIR=str(tmp), CONTROL_DIR=str(control), PUBLIC_DIR=str(tmp / "public"),
                MAP_PAGE=str(ROOT / "web" / "map.html"), SN2_NOW=str(now), HOST_NAME="Host", WEB_MAP="true",
                MAP_VEHICLES="true"))
            return json.loads((tmp / "public" / "map.json").read_text())["signals"]

        for i in range(10):
            at(1000 + 30 * i, 100000 + 10000 * i)
        at(1000 + 300 + 3600 + 60, 300000)
        kept = json.loads(next(tmp.glob("map-chart-*.json")).read_text())["signals"]
        assert sorted(kept) == ["0,0,Base", "3000,0,Tadpole"]
        # One left standing still shows once the delay has passed, and the base keeps its first sighting.
        assert at(1000 + 300 + 3600 + 60 + 900, 300000) == [[0, 0, "Base"], [3000, 0, "Tadpole"]]


def test_a_background_picture_too_large_or_of_another_format_is_left_out() -> None:
    import importlib.util
    import io
    from PIL import Image
    from unittest import mock
    spec = importlib.util.spec_from_file_location("map_chart", SCRIPT)
    chart = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(chart)

    def body(size, fmt):
        out = io.BytesIO()
        Image.new("1", size).save(out, fmt)
        return out.getvalue()

    class Reply:
        def __init__(self, b): self.b = b
        def read(self, n=-1): return self.b
        def __enter__(self): return self
        def __exit__(self, *a): return False
    for raw in (body((8193, 8193), "PNG"), body((16, 16), "GIF"), body((16, 16), "BMP")):
        with tempfile.TemporaryDirectory() as d, mock.patch.object(chart, "_OPEN", return_value=Reply(raw)):
            assert chart.fetch("https://tiles.example/0/0/0.png", Path(d)) is None
    with tempfile.TemporaryDirectory() as d, mock.patch.object(chart, "_OPEN", return_value=Reply(body((512, 512), "PNG"))):
        assert chart.fetch("https://tiles.example/0/0/0.png", Path(d)).size == (512, 512)
