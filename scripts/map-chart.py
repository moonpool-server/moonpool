#!/usr/bin/env python3
# Turns this host's own status.json into the data for its map page.
"""The map shows where each player was MAP_DELAY_MINUTES ago, the 50 m squares anyone has
visited (the rest stays under fog), the lifepods and the PDA signals everyone can see, all from
the game's own positions. A base is not drawn from the game's base actor, whose position can be far
from the rooms; a signal named at the base marks it. Nothing is published sooner than the delay; MAP_DELAY_MINUTES=0 publishes the last recorded position. A player
who left stays faded for an hour. Players are numbered ("Player 1") unless MAP_PLAYER_NAMES=true, and
always with SHOW_PLAYER_NAMES=false; one chart per branch and save.
A still of the map (map.png) goes beside the page for link previews and the card.
Off (WEB_MAP not true) withdraws the published files and keeps the chart.
"""
import hashlib
import math
import html
import io
import json
import os
import re
import shutil
import sys
import time
import urllib.error
import urllib.request
import warnings
from pathlib import Path

from PIL import Image, ImageColor, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
from sn2files import publish_theme, read_json, write_atomic  # noqa: E402  (beside this file)

STILL_W = 1200  # the still's width in pixels; link previews want about this
FOCUS_MIN_M = 800  # the still never shows less than this across
FOCUS_PAD_M = 150  # room around the outermost dot
STILL_VERSION = 6  # bump when the drawing changes, so a cached still is fetched again

KEEP_S = 3600  # how long a player's last spot stays, faded, after they leave
CELL_M = 50  # one square cleared from the fog
UU_PER_M = 100  # the game's units are centimetres
STALE_S = 180
ORIGIN_UU = 200  # a reading this close to the world's origin is a player without a body
ROUTE_GAP_S = 150  # two readings further apart than this are not joined
ROUTE_MAX_M_PER_S = 30  # faster than any vehicle: a teleport, not a route


def write_json(path, value):
    write_atomic(path, json.dumps(value, separators=(",", ":")))


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and value == value


def points(rows):
    """[x, y] in metres for each row with a position; an empty Lua table arrives as {}."""
    if not isinstance(rows, list):
        return []
    return [[round(r["x"] / UU_PER_M), round(r["y"] / UU_PER_M)]
            for r in rows if isinstance(r, dict) and number(r.get("x")) and number(r.get("y"))]


def signal_keys(status, tracked=True):
    """'x,y,name' for each PDA signal in status.json, so a renamed or moved signal is a new one.
    tracked=False leaves out signals that follow something, such as a vehicle or a player."""
    rows = status.get("signals")
    keys = []
    for r in rows if isinstance(rows, list) else []:
        if not (isinstance(r, dict) and number(r.get("x")) and number(r.get("y")) and isinstance(r.get("name"), str) and r["name"]):
            continue
        if r.get("tracked") is not False and not tracked:
            continue
        keys.append("%d,%d,%s" % (round(r["x"] / UU_PER_M), round(r["y"] / UU_PER_M), r["name"][:60]))
    return keys


def vehicles(players):
    """Whether signals that follow something (a vehicle and its parts) go on the map: only when asked
    for (MAP_VEHICLES=true), and never with player positions kept off it, which they could stand in for."""
    return players and os.environ.get("MAP_VEHICLES", "false") == "true"


def record(chart, status, host, now, players=True):
    """Adds this status to the chart. players=False (MAP_PLAYERS off) keeps no player positions, no
    visited squares and no signals that follow something, and drops those already kept."""
    if not players:
        chart.pop("divers", None)
        chart.pop("cells", None)
    if not number(status.get("ts")) or now - status["ts"] > STALE_S:
        return
    seen = chart.setdefault("lifepods", {})
    for x, y in points(status.get("lifepods")):
        seen.setdefault("%d,%d" % (x, y), now)
    seen = chart.setdefault("signals", {})
    wanted = signal_keys(status, tracked=vehicles(players))
    for key in signal_keys(status):
        if key not in wanted:  # one that follows something, kept from before it was switched off
            seen.pop(key, None)
    for key in wanted:
        first = seen[key][0] if isinstance(seen.get(key), list) else seen.get(key, now)
        seen[key] = [first, now]  # first and last seen
    for key, value in list(seen.items()):
        last = value[1] if isinstance(value, list) else value
        if now - last > KEEP_S:  # gone from the game, or moved, an hour ago
            del seen[key]
    if not players:
        return
    cells = chart.setdefault("cells", {})
    # The squares the host mod saw players in since its last write, read every 2 s (trail.lua).
    visited = status.get("visited")
    if status.get("visited_cell_m") == CELL_M and isinstance(visited, list):
        for key in visited:
            if isinstance(key, str) and re.fullmatch(r"-?[0-9]+,-?[0-9]+", key):
                cells.setdefault(key, {"t": now})
    divers = chart.setdefault("divers", {})
    players = status.get("players")
    for row in players if isinstance(players, list) else []:
        if not isinstance(row, dict) or row.get("name") == host or not isinstance(row.get("name"), str):
            continue
        if not (number(row.get("x")) and number(row.get("y"))):
            continue
        if abs(row["x"]) < ORIGIN_UU and abs(row["y"]) < ORIGIN_UU:  # no body yet (loading, respawning): not a place
            continue
        depth = round(row["depth_m"]) if number(row.get("depth_m")) else 0
        x, y = row["x"] / UU_PER_M, row["y"] / UU_PER_M
        samples = divers.setdefault(row["name"], [])
        for cx, cy in route(samples[-1] if samples else None, now, x, y):
            cells.setdefault("%d,%d" % (cx, cy), {"t": now})
        samples.append([now, round(x), round(y), depth])


def route(last, now, x, y):
    """The squares between a player's last recorded spot and this one, both ends included. Positions are
    read about once a minute, so a swimmer or a vehicle crosses many squares in between. Only a short,
    plausible step is filled in: after a long gap or a jump further than any vehicle goes in that time,
    only the new square counts."""
    end = (math.floor(x / CELL_M), math.floor(y / CELL_M))
    if not last or not 0 < now - last[0] <= ROUTE_GAP_S:
        return [end]
    dx, dy = x - last[1], y - last[2]
    dist = math.hypot(dx, dy)
    if dist > ROUTE_MAX_M_PER_S * (now - last[0]):
        return [end]
    steps = max(1, math.ceil(dist / (CELL_M / 4)))
    out = {(math.floor((last[1] + dx * i / steps) / CELL_M), math.floor((last[2] + dy * i / steps) / CELL_M)) for i in range(steps + 1)}
    out.add(end)
    return sorted(out)


def background(status, env, data, public):
    """The host's own map for the game branch in force, from map-background.json in the
    data volume: {"public": ..., "experimental": ...}. A branch's value is one entry or a
    list of them laid side by side, each with url (a tile address with {z}, or a picture's
    address, or a file in the volume), bounds in game units [left, top, right, bottom] and
    optionally max_zoom. None ships with this project."""
    entries = read_json(data / "map-background.json", {})
    branch = status.get("branch") or env.get("STEAM_BRANCH") or "public"
    entry = entries.get(branch) if isinstance(entries, dict) else None
    items = entry if isinstance(entry, list) else [entry]
    out = []
    for i, item in enumerate(items):
        if not isinstance(item, dict):
            continue
        source, bounds, max_zoom = item.get("url"), item.get("bounds"), item.get("max_zoom", 8)
        if not (isinstance(source, str) and source and isinstance(bounds, list) and len(bounds) == 4
                and all(number(v) for v in bounds) and number(max_zoom)
                and bounds[0] != bounds[2] and bounds[1] != bounds[3]):
            print("map-chart: map-background.json: %s needs url and four bounds" % branch, file=sys.stderr)
            continue
        if "://" not in source:
            name = Path(source).name
            served = "map-background-%d%s" % (i, Path(name).suffix)
            shutil.copyfile(data / name, public / served)
            source = served
        out.append({"url": source, "tiles": "{z}" in source, "max_zoom": max_zoom,
                    "bounds": [v / UU_PER_M for v in bounds], **({"credit": item["credit"]} if isinstance(item.get("credit"), str) and item["credit"] else {})})
    return out


def published(chart, status, world, delay_s, now, names=True):
    rows = status.get("players")
    online = {r.get("name") for r in rows if isinstance(r, dict)} if isinstance(rows, list) else set()
    divers = []
    for name, samples in list(chart.get("divers", {}).items()):
        if now - samples[-1][0] > delay_s + KEEP_S:
            del chart["divers"][name]
            continue
        due = [s for s in samples if now - s[0] >= delay_s]
        if not due:
            continue
        samples[:] = samples[samples.index(due[-1]):]  # older ones will never be shown
        _, x, y, depth = due[-1]
        here = name in online
        divers.append({"name": name, "x": x, "y": y, "depth": depth, "online": here,
                       "left_minutes": None if here else (now - samples[-1][0]) // 60})
    explored = sorted([int(v) * CELL_M for v in key.split(",")] for key, cell in chart.get("cells", {}).items()
                      if now - cell["t"] >= delay_s)
    divers.sort(key=lambda d: d["name"].lower())
    if not names:
        for i, d in enumerate(divers):
            d["name"] = "Player %d" % (i + 1)

    def settled(kind):
        current = {"%d,%d" % (x, y) for x, y in points(status.get(kind))}
        return sorted([int(v) for v in key.split(",")] for key, first in chart.get(kind, {}).items()
                      if key in current and now - first >= delay_s)
    # A signal shows once it has stood unchanged for the delay, like everything else here.
    current = set(signal_keys(status, tracked=vehicles(os.environ.get("MAP_PLAYERS", "true") == "true")))
    signals = sorted([int(k.split(",", 2)[0]), int(k.split(",", 2)[1]), k.split(",", 2)[2]]
                     for k, seen in chart.get("signals", {}).items()
                     if k in current and now - (seen[0] if isinstance(seen, list) else seen) >= delay_s)
    return {"world": world, "delay_minutes": delay_s // 60, "updated": now, "refresh_seconds": refresh_seconds(), "cell_m": CELL_M, "explored": explored,
            "divers": divers, "lifepods": settled("lifepods"), "signals": signals}


def refresh_seconds():
    """How often an open page asks for map.json: MAP_REFRESH_SECONDS, 60 unless set, never under 10."""
    try:
        return max(10, int(os.environ.get("MAP_REFRESH_SECONDS") or 60))
    except ValueError:
        return 60


class _HttpsOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return super().redirect_request(req, fp, code, msg, headers, newurl) if newurl.startswith("https://") else None


_OPEN = urllib.request.build_opener(_HttpsOnly).open
MAX_PICTURE_BYTES = 20 * 1024 * 1024  # a tile or picture past this is treated as missing


def fetch(url, cache):
    """One tile or picture, kept in the data volume so a still costs the network once."""
    path = cache / hashlib.sha256(url.encode()).hexdigest()
    if not url.startswith("https://"):
        print(f"map: {url} is not https, left out", file=sys.stderr)
        return None
    if not path.exists():
        try:
            with _OPEN(urllib.request.Request(url, headers={"User-Agent": "moonpool"}), timeout=10) as r:
                body = r.read(MAX_PICTURE_BYTES + 1)
            if len(body) > MAX_PICTURE_BYTES:
                print(f"map: {url} is over {MAX_PICTURE_BYTES // (1024 * 1024)} MB, left out", file=sys.stderr)
                body = b""
            path.write_bytes(body)
        except urllib.error.HTTPError as err:
            if err.code != 404:
                raise
            path.write_bytes(b"")  # a tile the set doesn't have: empty sea
    if path.stat().st_size == 0:
        return None
    return picture(path.read_bytes(), url)


PICTURE_FORMATS = ("PNG", "JPEG", "WEBP")
MAX_PICTURE_PIXELS = 8192 * 8192  # a tile is 512 x 512; a whole-world picture is drawn 2048 across
Image.MAX_IMAGE_PIXELS = MAX_PICTURE_PIXELS


def picture(body, label):
    """A PNG, JPEG or WebP of at most MAX_PICTURE_PIXELS, decoded; anything else is left out."""
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            img = Image.open(io.BytesIO(body), formats=PICTURE_FORMATS)
            if img.width * img.height > MAX_PICTURE_PIXELS:
                raise ValueError("%d x %d pixels is over %d" % (img.width, img.height, MAX_PICTURE_PIXELS))
            return img.convert("RGBA")
    except (OSError, ValueError, Image.DecompressionBombWarning, Image.DecompressionBombError) as err:
        print(f"map: {label}: {err}, left out", file=sys.stderr)
        return None


def union(items):
    xs = [v for it in items for v in (it["bounds"][0], it["bounds"][2])]
    ys = [v for it in items for v in (it["bounds"][1], it["bounds"][3])]
    return [min(xs), min(ys), max(xs), max(ys)]


def focus(page, world):
    """Where the action is: the lifepods, signals and explored squares with room around them, at least FOCUS_MIN_M
    across and twice as wide as tall, kept inside the world. None when there are none, so the
    still shows the whole world."""
    pts = [(x, y) for x, y in page["lifepods"]] + [(s[0], s[1]) for s in page.get("signals", [])]
    if not pts:
        return None
    cell = page.get("cell_m", CELL_M)
    pts += [(x + d, y + d) for x, y in page.get("explored") or [] for d in (0, cell)]
    wl, wr = min(world[0], world[2]), max(world[0], world[2])
    wt, wb = min(world[1], world[3]), max(world[1], world[3])
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    w = max(FOCUS_MIN_M, max(xs) - min(xs) + 2 * FOCUS_PAD_M, 2 * (max(ys) - min(ys) + 2 * FOCUS_PAD_M))
    w = min(w, wr - wl, 2 * (wb - wt))
    h = w / 2
    cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
    l = min(max(cx - w / 2, wl), wr - w)
    t = min(max(cy - h / 2, wt), wb - h)
    region = [l, t, l + w, t + h]
    return region if world[1] <= world[3] else [l, t + h, l + w, t]


def backdrop(bgs, public, cache, region=None):
    """The backgrounds as one picture plus the metres its edges stand for, or a dark canvas.
    With a region, only that part, from tiles sharp enough for the still's width."""
    bg = bgs[0] if bgs else None
    if bg and bg["tiles"]:
        left, top, right, bottom = bg["bounds"]
        zoom = 2  # 4 x 4 tiles of 512 px: 2048 px across the whole world
        if region:
            share = abs(region[2] - region[0]) / abs(right - left)
            while zoom < min(bg["max_zoom"], 6) and share * 512 * (1 << zoom) < STILL_W:
                zoom += 1
        n = 1 << zoom
        w, h = (right - left) / n, (bottom - top) / n
        if region:
            x0, x1 = max(0, math.floor((region[0] - left) / w)), min(n, math.ceil((region[2] - left) / w))
            y0, y1 = max(0, math.floor((region[1] - top) / h)), min(n, math.ceil((region[3] - top) / h))
        else:
            x0, x1, y0, y1 = 0, n, 0, n
        canvas = Image.new("RGBA", (512 * (x1 - x0), 512 * (y1 - y0)), COLOURS["ink"] + (255,))
        rows, cols = set(), set()
        for y in range(y0, y1):
            for x in range(x0, x1):
                tile = fetch(bg["url"].format(z=zoom, x=x, y=y), cache)
                if tile is not None:
                    canvas.paste(tile, ((x - x0) * 512, (y - y0) * 512), tile); rows.add(y); cols.add(x)
        if region:
            px = 512 / w
            box = tuple(round(v) for v in ((region[0] - left) * px - x0 * 512, (region[1] - top) * (512 / h) - y0 * 512,
                                            (region[2] - left) * px - x0 * 512, (region[3] - top) * (512 / h) - y0 * 512))
            return canvas.crop(box), region
        if not rows:
            return canvas, bg["bounds"]
        # Only the rows and columns the set has tiles for: no empty sea around the still.
        x0, x1, y0, y1 = min(cols), max(cols) + 1, min(rows), max(rows) + 1
        canvas = canvas.crop((x0 * 512, y0 * 512, x1 * 512, y1 * 512))
        return canvas, [left + x0 * w, top + y0 * h, left + x1 * w, top + y1 * h]
    if bg:
        left, top, right, bottom = union(bgs)
        px = 2048 / (right - left)
        canvas = Image.new("RGBA", (2048, max(1, round((bottom - top) * px))), COLOURS["ink"] + (255,))
        for it in bgs:  # pictures only here; a tile set is the first entry or not at all
            if it["tiles"]:
                continue
            src = fetch(it["url"], cache) if "://" in it["url"] else picture((public / it["url"]).read_bytes(), it["url"])
            if src is None:
                continue
            l, t, r, b = it["bounds"]
            box = (round((l - left) * px), round((t - top) * px), round((r - left) * px), round((b - top) * px))
            src = src.resize((max(1, box[2] - box[0]), max(1, box[3] - box[1])))
            canvas.paste(src, box[:2], src)
        if region:
            box = tuple(round(v) for v in ((region[0] - left) * px, (region[1] - top) * px,
                                            (region[2] - left) * px, (region[3] - top) * px))
            return canvas.crop(box), region
        return canvas, [left, top, right, bottom]
    if region:
        canvas = Image.new("RGBA", (1024, 512), COLOURS["ink"] + (255,))
        return canvas, region
    return Image.new("RGBA", (1024, 1024), COLOURS["ink"] + (255,)), [-2560, 2560, 2560, -2560]


# The still's colours, read from the published theme.css (the page's own tokens); these are only
# what is used when a token is missing or unreadable.
COLOURS = {"ink": (4, 18, 26), "rule": (28, 59, 71), "text": (233, 239, 232), "life": (255, 90, 79), "beacon": (242, 204, 96)}


def load_colours(public):
    try:
        css = (Path(public) / "theme.css").read_text(encoding="utf-8")
    except OSError:
        return
    for name in COLOURS:
        m = re.search(r"--" + name + r"\s*:\s*(#[0-9a-fA-F]{3,8})\b", css)
        if m:
            try:
                COLOURS[name] = ImageColor.getrgb(m.group(1))[:3]
            except ValueError:
                pass


def still(page, bg, public, cache):
    """map.png: the backdrop around the action under the same fog as the page, with the lifepods
    and signals on it."""
    world = union(bg) if bg else [-10 ** 7, 10 ** 7, 10 ** 7, -10 ** 7]
    img, (left, top, right, bottom) = backdrop(bg, public, cache, focus(page, world))
    scale = STILL_W / img.width
    img = img.resize((STILL_W, round(img.height * scale)), Image.LANCZOS)
    sx, sy = img.width / (right - left), img.height / (bottom - top)

    def at(x, y):
        return ((x - left) * sx, (y - top) * sy)

    if bg and page["explored"] is not None:  # the picture shows only what someone has visited
        shroud = Image.new("L", img.size, 255)
        hole = ImageDraw.Draw(shroud)
        r = page["cell_m"] * 1.1 * sx
        for x, y in page["explored"]:
            px, py = at(x + page["cell_m"] / 2, y + page["cell_m"] / 2)
            hole.ellipse([px - r * 0.85, py - r * 0.85, px + r * 0.85, py + r * 0.85], fill=0)
        shroud = shroud.filter(ImageFilter.GaussianBlur(r * 0.25))
        img = Image.composite(Image.new(img.mode, img.size, COLOURS["ink"] + ((255,) if img.mode == "RGBA" else ())), img, shroud)
    draw = ImageDraw.Draw(img)
    if not bg:  # nothing behind the marks: a 100 m grid, so the picture reads as a chart
        step = 100
        for gx in range(math.ceil(min(left, right) / step) * step, int(max(left, right)) + 1, step):
            draw.line([at(gx, top), at(gx, bottom)], fill=COLOURS["rule"], width=1)
        for gy in range(math.ceil(min(top, bottom) / step) * step, int(max(top, bottom)) + 1, step):
            draw.line([at(left, gy), at(right, gy)], fill=COLOURS["rule"], width=1)
    marks = ([(x, y, COLOURS["life"]) for x, y in page["lifepods"]]
             + [(s[0], s[1], COLOURS["beacon"]) for s in page.get("signals", [])])
    r = max(8, img.width // 90)  # big enough to read once the picture is shown at half size or less
    for x, y, fill in marks:
        px, py = at(x, y)
        draw.ellipse([px - r, py - r, px + r, py + r], fill=fill, outline=COLOURS["text"], width=max(2, r // 4))
    out = io.BytesIO()
    img.convert("RGB").save(out, "PNG", optimize=True)
    return out.getvalue()


def render_page(template, page, public_url, theme=""):
    """The page with its link-preview tags filled in; absolute addresses need the public url."""
    world = page["world"] or "World map"
    about = ("Where players were on %s about %d minutes ago." % (world, page["delay_minutes"])
             if page["explored"] is not None else "A map of %s." % world)
    image = (public_url.rstrip("/") + "/map.png") if public_url else "map.png"
    return (template.replace("{{WORLD}}", html.escape(world)).replace("{{ABOUT}}", html.escape(about))
            .replace("{{IMAGE}}", html.escape(image)).replace("{{THEME}}", html.escape(theme)))


def main():
    data = Path(os.environ.get("DATA_DIR", "/data"))
    control = Path(os.environ.get("CONTROL_DIR", data / "control"))
    public = Path(os.environ.get("PUBLIC_DIR", data / "public"))
    # The admin's own page, templates/map.html in the data volume, wins over the shipped one;
    # MAP_PAGE names another file outright. It is a whole page the admin owns, scripts and all.
    own = data / "templates" / "map.html"
    page = Path(os.environ.get("MAP_PAGE") or (own if own.is_file() else "/opt/sn2/web/map.html"))
    if os.environ.get("WEB_MAP", "false") != "true":
        for name in ("map.html", "map.json", "map.png"):
            (public / name).unlink(missing_ok=True)
        return 0
    now = int(os.environ.get("SN2_NOW") or time.time())
    try:
        delay_s = max(0, int(os.environ.get("MAP_DELAY_MINUTES") or 15)) * 60
    except ValueError:
        delay_s = 15 * 60
    status = read_json(control / "status.json", {})
    status = status if isinstance(status, dict) else {}
    world_key = "%s-%s" % (status.get("branch") or os.environ.get("STEAM_BRANCH") or "public", status.get("save") or "default")
    store = data / ("map-chart-%s.json" % re.sub(r"[^A-Za-z0-9_.-]", "_", world_key))
    chart = read_json(store, {})
    chart = chart if isinstance(chart, dict) else {}
    players = os.environ.get("MAP_PLAYERS", "true") == "true"
    record(chart, status, os.environ.get("HOST_NAME", "SN2 Host"), now, players)
    public.mkdir(parents=True, exist_ok=True)
    names = os.environ.get("MAP_PLAYER_NAMES", "false") == "true" and os.environ.get("SHOW_PLAYER_NAMES", "false") == "true"
    page_data = published(chart, status, os.environ.get("WORLD_NAME", ""), delay_s, now, names)
    if not players:  # no dots and no fog: the chart holds no player positions or visited squares
        page_data["divers"], page_data["explored"] = [], None
    if os.environ.get("MAP_SIGNALS", "true") != "true":
        page_data["signals"] = []
    write_json(store, chart)
    try:
        page_data["backgrounds"] = background(status, os.environ, data, public)
    except OSError as err:
        page_data["backgrounds"] = []
        print("map-chart: no background: %s" % err, file=sys.stderr)
    page_data["background"] = page_data["backgrounds"][0] if page_data["backgrounds"] else None
    # The still only when what it shows changed: the explored places, lifepods, signals or backdrop.
    sig = hashlib.sha256(json.dumps([STILL_VERSION, page_data["explored"], page_data["signals"], page_data["lifepods"],
                                     page_data["backgrounds"]], sort_keys=True).encode()).hexdigest()[:16]
    page_data["still"] = sig
    write_json(public / "map.json", page_data)
    theme = publish_theme(data, public, Path(__file__).resolve().parent.parent / "web")
    load_colours(public)
    write_atomic(public / "map.html", render_page(page.read_text(encoding="utf-8"), page_data, os.environ.get("MAP_PUBLIC_URL", ""), theme))
    if chart.get("still") != sig or not (public / "map.png").exists():
        cache = data / "map-tiles"
        cache.mkdir(exist_ok=True)
        try:
            write_atomic(public / "map.png", still(page_data, page_data["backgrounds"], public, cache))
            chart["still"] = sig
            write_json(store, chart)
        except (OSError, ValueError, Image.DecompressionBombError) as err:  # a picture too large to decode is no still, not a crash
            print("map-chart: no still: %s" % err, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
