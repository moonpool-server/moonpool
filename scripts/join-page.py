#!/usr/bin/env python3
"""The join page: one static render of the game's current Steam lobby into public/join.html.

Without a lobby it's a retrying "starting" page. With published mods the launcher leads
and nothing joins by itself; otherwise the page hands off to Steam on its own.
"""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

from jinja2 import FileSystemLoader, StrictUndefined, TemplateError, select_autoescape
from jinja2.sandbox import SandboxedEnvironment

sys.path.insert(0, str(Path(__file__).resolve().parent))
import steamfile  # noqa: E402  (beside this file)
from sn2files import publish_theme, read_json, write_atomic  # noqa: E402

HERE = Path(__file__).resolve().parent


def map_still(public):
    """The map's still picture for beside the card: its address with the still's own stamp, so a new picture is
    fetched and an unchanged one is not; "" when the map is off or has no picture yet."""
    if not ((public / "map.html").is_file() and (public / "map.png").is_file()):
        return ""
    stamp = read_json(public / "map.json", {})
    return "map.png?" + str(stamp.get("still") or "") if isinstance(stamp, dict) else "map.png"


def map_facts(public):
    """One line on what the map shows, from its published map.json: how far behind it is and how many
    players, lifepods and signals are on it, as separate items. [] when the map is off or says nothing."""
    page = read_json(public / "map.json", {})
    if not isinstance(page, dict) or not (public / "map.html").is_file():
        return []

    def count(n, one, many):
        return f"{n} {one if n == 1 else many}" if n else ""
    try:
        delay = int(page.get("delay_minutes") or 0)
    except (TypeError, ValueError):
        delay = 0
    parts = [f"{delay} min behind" if delay else "",
             count(len(page.get("divers") or []), "player", "players"),
             count(len(page.get("lifepods") or []), "lifepod", "lifepods"),
             count(len(page.get("signals") or []), "signal", "signals")]
    return [x for x in parts if x]


def version_rows(manifest, public, branch, build):
    """The page's version strip, as {label, value, warn}; a value the server can't read is left out."""
    rows = []

    def row(label, value, warn=False):
        if value:
            rows.append({"label": label, "value": value, "warn": warn})

    when = steamfile.get(manifest, "LastUpdated")
    if build and when.isdigit() and int(when):
        day = time.gmtime(int(when))
        row("Game build", f"{build} \u00b7 {day.tm_mday} {time.strftime('%b', day)}")
    else:
        row("Game build", build)
    row("Branch", branch[:1].upper() + branch[1:], branch not in ("", "public"))
    loader = read_json(public / "mods.json", {})
    loader = loader.get("ue4ss") if isinstance(loader, dict) else None
    found = re.match(r"UE4SS_v([0-9]+(?:\.[0-9]+)*(?:-[0-9]+)?)", str(loader.get("asset") or "")) if isinstance(loader, dict) else None
    row("Mod loader", f"UE4SS {found.group(1)}" if found else "")
    row("Moonpool", os.environ.get("MOONPOOL_VERSION") or "")
    return rows


def render_join(search, values):
    """The page from the first join.html.j2 on `search`, in a sandbox with every variable
    required; None when that template cannot render."""
    env = SandboxedEnvironment(loader=FileSystemLoader(search), autoescape=select_autoescape(["j2", "html"]),
                               undefined=StrictUndefined)
    try:
        return env.get_template("join.html.j2").render(**values)
    except TemplateError as err:
        print(f"join page: the template in {search[0]} did not render ({err}); using the shipped page", file=sys.stderr)
        return None


BANNER_TYPES = (".png", ".jpg", ".jpeg", ".webp", ".gif")


def publish_banner(templates, public):
    """The host's own picture for the top of the page, templates/banner.<png|jpg|jpeg|webp|gif>, copied
    into the web root; its address with a fingerprint of its content, so a new picture is not hidden by a
    cache, or "" when there is none (and any old copy goes)."""
    def plain(p):  # a regular file directly in templates, never a link to something else
        return p.is_file() and not p.is_symlink() and p.resolve().parent == templates.resolve()
    found = None if templates.is_symlink() else next((templates / f"banner{ext}" for ext in BANNER_TYPES if plain(templates / f"banner{ext}")), None)
    for ext in BANNER_TYPES:
        old = public / f"banner{ext}"
        if old.is_file() and (found is None or old.name != found.name):
            old.unlink()
    if found is None:
        return ""
    target = public / found.name
    if not target.is_file() or target.read_bytes() != found.read_bytes():
        tmp = public / (found.name + ".tmp")
        shutil.copyfile(found, tmp)
        os.replace(tmp, target)
    return found.name + "?" + hashlib.sha256(target.read_bytes()).hexdigest()[:12]


def main():
    data = Path(os.environ.get("DATA_DIR") or "/data")
    run = Path(os.environ.get("RUN_DIR") or data / "run")
    public = Path(os.environ.get("PUBLIC_DIR") or data / "public")
    control = Path(os.environ.get("SN2_CONTROL_DIR") or data / "control")
    session_file = Path(os.environ.get("SESSION_FILE") or run / "mod-session.json")
    public.mkdir(parents=True, exist_ok=True)

    try:
        session = json.loads(session_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        session = {}
    lobby, sid = str(session.get("lobby_id") or ""), str(session.get("host_steamid") or "")
    if lobby.startswith("0x"):
        lobby = str(int(lobby, 16))
    join = friend = ""
    if re.fullmatch(r"[0-9]+", lobby) and re.fullmatch(r"[0-9]{17}", sid):
        join = f"steam://joinlobby/1962700/{lobby}/{sid}"
        friend = f"https://steamcommunity.com/profiles/{sid}"

    # Each mod's public numbers as mod-stats.py last wrote them; mod-service.sh refreshes that file
    # in the background, so the page never waits on GitHub or CurseForge.
    stats_file = run / "mod-stats.json"
    # The server's mod list as HTML (plugins-section.py), empty when there is none.
    try:
        modnote = subprocess.run([sys.executable, str(HERE / "plugins-section.py"), str(control / "plugins.yaml"), str(public),
                                  str(stats_file)],
                                 capture_output=True, text=True, timeout=30).stdout
    except (OSError, subprocess.SubprocessError):
        modnote = ""
    # The launcher's button and the mod list go to different places on the page.
    mod_action, _, mod_list = modnote.partition("<!--mod-list-->")
    try:
        published = len(json.loads((public / "mods.json").read_text(encoding="utf-8")).get("mods") or []) > 0
    except (OSError, ValueError, AttributeError):
        published = False

    # The Steam branch and build the server runs: a player on another branch cannot join.
    manifest = os.environ.get("SN2_APPMANIFEST") or str(Path(os.environ.get("WINEPREFIX") or data / "wine")
                                                      / "drive_c/Program Files (x86)/Steam/steamapps/appmanifest_1962700.acf")
    build = steamfile.get(manifest, "buildid")
    branch = steamfile.get(manifest, "BetaKey") or os.environ.get("STEAM_BRANCH") or ""
    if build and not branch:
        branch = "public"

    refresh = "" if not join else ("" if published else f"1;url={join}")
    if not join:
        refresh = "15"
    # The admin's own copy of the page, templates/join.html.j2 in the data volume, wins over the
    # shipped one. A copy that fails to render is said in the log and the shipped page is used.
    banner = publish_banner(data / "templates", public)
    values = dict(world=os.environ.get("WORLD_NAME") or "Subnautica 2 server", join=join, friend=friend, refresh=refresh, banner=banner,
                  modnote=modnote, mod_action=mod_action, mod_list=mod_list, mods_published=published, build=build, branch=branch, branch_label=branch[:1].upper() + branch[1:],
                  versions=version_rows(manifest, public, branch, build), updating=steamfile.update_pending(manifest),
                  map=map_still(public), map_facts=map_facts(public))
    shipped = str(HERE.parent / "web")
    values["theme"] = publish_theme(data, public, shipped)
    values["game"] = os.environ.get("GAME_NAME") or "Subnautica 2"  # said on the page, so a visitor knows what this joins
    html = render_join([str(data / "templates"), shipped], values)
    if html is None:
        html = render_join([shipped], values)
    write_atomic(public / "join.html", html)
    return 0


if __name__ == "__main__":
    sys.exit(main())
