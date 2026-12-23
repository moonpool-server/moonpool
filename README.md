# Moonpool

Hosts a Subnautica 2 co-op world from a Docker container, so the world stays up when the player who owns it is offline.

- It runs the Windows game and the Windows Steam client under Wine, signed in to a Steam account you provide.
- The game starts with `-nullrhi`, so no GPU is used.
- Unofficial and non-commercial. Not affiliated with Unknown Worlds, KRAFTON or Valve.
- The repo holds no game files and no prebuilt image. Steam downloads the game into a Docker volume on your machine.
- Running it appears to conflict with the game's EULA and the Steam Subscriber Agreement. Read [Risk](#risk) first.

![A demo server's join page: Play with mods, the mod list and the live map](docs/images/join-page.png)

![The demo's map over a made-up cartoon chart, fog off: two players, the lifepod and two signals](docs/images/map.png)

## How it works

```mermaid
flowchart LR
  players(["Players"]) -- "Join Game, through Steam" --> game
  players -- "join page, mods" --> web
  discord(["Discord card"]) -- "Join, Map" --> web
  you(["You"]) -- "Steam sign-in, once" --> viewer
  subgraph host["Your machine, in Docker"]
    direction TB
    game["Subnautica 2 and Steam under Wine<br/>+ host mod: saves, admin, status"]
    web["Web on 8081<br/>join page, map, signed mod list"]
    viewer["Viewer on 8080<br/>local by default"]
  end
```

| Part | What it is | Where |
|---|---|---|
| Game container | Wine, the Steam client, the game, the UE4SS mod loader and the host mod | `Dockerfile`, `docker/`, `scripts/`, `mod/` |
| Web | static files served by lighttpd: join page, mod list, map | `web/`, `scripts/mod-service.sh` |
| Viewer | noVNC onto the container's desktop, for the Steam sign-in | `docker/` |
| Backup container | offen/docker-volume-backup, archiving staged copies of the saves | `compose.yaml` |
| `bin/moonpool` | the admin command, run on the Docker host | `bin/moonpool help` |
| Launcher | a PowerShell script that installs a server's mods on a player's Windows PC | `client/` |

## What you need

| Need | Detail |
|---|---|
| Machine | x86-64. The image is built from amd64-only downloads; ARM is not built or tested. |
| Docker | Engine 26.0 and Compose 2.26 or newer (`compose.yaml` mounts a volume subpath), on Linux or Docker Desktop. |
| Python | 3.8 or newer, for `bin/moonpool`. |
| Size | For 4 players about 4 cores, 8 GB of memory and 40 GB of SSD. Two players was measured; four is scaled from it ([Size](docs/operating.md#size)). |
| Steam account | One that owns the game and is used only for hosting. Its sign-in is stored in the data volume, and anyone with that volume can use it. |
| Players | Their own copy of the game on Steam, on the same branch and build as the server. |

- On Windows, use Docker Desktop and run the commands below in its WSL shell. `bin\moonpool.cmd` runs the admin command from PowerShell or cmd. A Docker Engine installed inside a WSL distro stops when WSL shuts the idle distro down ([details](docs/operating.md#when-somethings-wrong)).
- The default is 4 player slots. `PLAYER_SLOTS` takes 1 to 63; more than 4 is less proven.
- Xbox and Game Pass players join by friend code. That path is experimental ([guide](docs/operating.md#xbox-and-game-pass-players)).

## Start it

```sh
git clone https://github.com/moonpool-server/moonpool.git
cd moonpool
git checkout "$(git describe --tags --abbrev=0 --match 'v[0-9]*')"
cp .env.example .env
docker compose up -d --build
```

1. Open `http://127.0.0.1:8080/vnc.html` and sign the hosting account in to Steam. `bin/moonpool diag viewer` shows the viewer password. From another machine: `ssh -L 8080:127.0.0.1:8080 you@server`.
2. Wait for the game to download and the world to load: `docker compose logs -f sn2`. Moonpool presses Steam's install and location buttons. It does not press a licence prompt; accept that yourself in the viewer.
3. `bin/moonpool status` says when the world is hosted.
4. Choose who can join. Players join through the hosting account's Steam friends list.

   | Who gets in | Set in `.env` | You do |
   |---|---|---|
   | people you accept | nothing (the default) | accept their friend request in the viewer |
   | people you invite | `AUTO_ACCEPT_FRIENDS=1` | `bin/moonpool players invite <steamid64 or profile link>`; their request is accepted at the next check, once a minute |
   | anyone who asks | `AUTO_ACCEPT_FRIENDS=1`, `ALLOWLIST_ONLY=false` | nothing; `PLAYER_SLOTS` and the ban list still apply |

   Anyone already on the hosting account's friends list can join in every mode. `bin/moonpool ban add` blocks one.

5. Players press Join Game on the hosting account in Steam, or open `http://<server>:8081/join`.

`docker compose down -v` deletes both volumes: the world, the Steam sign-in and the mod-list signing key.

## Players

| To | A player |
|---|---|
| Join without mods | adds the hosting account as a Steam friend and presses Join Game, or opens the join page. Nothing to install. |
| Join with mods | installs the launcher once from the join page (Windows, Steam), then presses **Play with mods**. |

The launcher is [moonpool-setup.cmd](https://github.com/moonpool-server/moonpool/releases/latest/download/moonpool-setup.cmd) from this repo's latest release. Each time it runs it:

- shows new or changed mods and the site each comes from, and asks before installing
- checks each mod archive against the hash in the server's signed mod list before unpacking it
- turns the mods off when the game closes. If the launcher is killed mid-game they stay on until its next run or the "Subnautica 2 (without Moonpool mods)" shortcut.

![The launcher asking which of the demo's mods to install, with the site each comes from](docs/images/launcher-install.png)

- Mods run with the player's Windows rights. Nobody reviews them; the signature only shows the list came from that server.
- The launcher runs as the signed-in user and does not ask for administrator rights.
- What it changes on a player's PC, and uninstalling: [docs/mods.md](docs/mods.md#on-the-players-pc).

## Admins

### Gameplay defaults

`PRESET=stock` (the default) leaves the game's rules alone. `PRESET=friends` turns on the changes below. Each has its own setting in [.env.example](.env.example).

| Change | Effect with `PRESET=friends` | Setting |
|---|---|---|
| Shared unlocks | each joining player gets the host's base-piece, tool and blueprint unlocks | `UNLOCK_REPLAY` |
| Story start | the first lifepod goals complete once a player arrives | `STORY_GOALS` |
| Voice range warning | a private signal marks another player who is out of voice range (100 m) | `VOICE_WARN`, `VOICE_RANGE_M` |
| Hotbar slots | with a slot mod on the server and the player, each player gets up to 10 slots ([details](docs/mods.md#hotbar-slots)) | `TOOLBAR_SLOTS` |
| Launch hold | new joins wait while a lifepod launch cinematic plays. Unproven. | `LIFEPOD_JOIN_HOLD` |
| Empty server | after 10 minutes empty the in-game clock stops; after 2 minutes the frame cap drops to 10 | `IDLE_FREEZE_MINUTES`, `IDLE_MAX_FPS`, `IDLE_SLOW_MINUTES` |
| Join speed | the server sends each player up to 300000 bytes a second instead of the game's 100000 | `NET_MAX_CLIENT_RATE` |

Under both presets the hosting account is taken out of the player list and its body is hidden (`HOST_PRUNE`, `HIDE_HOST_BODY`, both `true` by default).

### Worlds and backups

```sh
bin/moonpool server import SaveGames.zip      # host a world from a player's PC
bin/moonpool server export                    # the hosted world as a zip
bin/moonpool server restore <backup.tar.gz>   # put a backup back
bin/moonpool server pack                      # worlds, .env, the mod-list key and settings in one file
bin/moonpool server unpack <file.tar.gz>      # put a packed server back, here or on another PC
```

- If the game can't load an imported world, the previous one is hosted again.
- The backup container archives the saves to `./backups` every 30 minutes and keeps archives 7 days (`BACKUP_CRON`, `BACKUP_RETENTION_DAYS`).
- A packed server holds `.env` and the signing key. Keep the file like a password.
- Restore has not been tried with players on. Loading an exported world on a player's PC has not been tried.
- Detail: [Backups](docs/operating.md#backups), [Bring your world](docs/operating.md#bring-your-world), [Move the server to another PC](docs/operating.md#move-the-server-to-another-pc).

### Mods

```sh
cp examples/plugins.example.yaml plugins.yaml   # list each mod with its download link
bin/moonpool mods publish plugins.yaml
```

The server signs the list with its own key, and the join page then offers **Play with mods**. Server-side mods go in the data volume. Both kinds: [docs/mods.md](docs/mods.md).

### In-game admin

List admins by Epic ID in `ADMINS`. An admin gives an order by renaming any PDA signal; the answer comes back in the signal's name and as a notification.

| Rename a signal to | Does | Needs |
|---|---|---|
| `!help` | lists the orders | |
| `!kick NAME` | removes a player | |
| `!time 12:00`, `!weather NAME` | sets the clock or the weather | |
| `!slots 8` | changes the player cap | |
| `!give titanium 10`, `!give john titanium 10` | gives an item to you or to a player | console commands on |
| `!heal`, `!heal john`, `!heal all` | heals, and sets oxygen, food and water to 100 | console commands on |
| `!who` | who is on, with Epic ID and ping | console commands on |
| `!undo` | removes the nearest thing of the class you last spawned | console commands on |

- Console commands are off by default. [Turning them on](docs/admin.md#console-commands) also lets admins send other game console lines, except those on the `deny` list in `console.json`.
- The game runs a console cheat line from any connected player. The host mod drops lines from anyone not in `ADMINS` and makes no Host call until that gate is in place (`CHEAT_GATE=off` turns the gate off).
- If the host mod can't stop a line, the game may run it; the log says so and a non-admin sender is removed. That removal has not been tested with a second player ([details](docs/admin.md#the-games-cheat-panel-and-who-it-obeys)).
- The admin panel is an optional client mod in `client-mods/MoonpoolConsole`: F2 opens a search over items and commands. It grants nothing; the same gate decides.

![The admin panel: a search for copper lists Copper, Copper Wire and Copper Ingot; under it the actions Give, Spawn and Equip, who the item is for, and the line Enter sends](docs/images/admin-panel.png)

All of it: [docs/admin.md](docs/admin.md).

### Other features

| Feature | How | Detail |
|---|---|---|
| Scheduled restart with a warning to players | `RESTART_CRON`, `RESTART_WARNING_SECONDS` | [.env.example](.env.example) |
| Announcements | `bin/moonpool notify <text>`, `MOTD` | `bin/moonpool help` |
| Kick and ban | `bin/moonpool players kick`, `bin/moonpool ban add` | [Joining](docs/operating.md#joining) |
| More than one world on a machine | `bin/moonpool-instance add`; one Steam account per world | [guide](docs/operating.md#more-than-one-world) |
| Discord card with status and Join and Map buttons | `DISCORD_WEBHOOK_URL` | [guide](docs/operating.md#discord-card) |
| Map of where players were | `WEB_MAP=true` | [docs/map.md](docs/map.md) |
| Public address | a Cloudflare tunnel (`TUNNEL`), or any address you set in `SN2_PUBLIC_URL` | [guide](docs/operating.md#public-address) |
| Fewer saves | `SAVE_EVERY_MINUTES` replaces the game's 2-minute autosave | [Backups](docs/operating.md#backups) |
| Your own scripts | `hooks/on-event` and `crontab` in the data volume | [guide](docs/operating.md#hooks-and-scheduled-jobs) |
| Your own look | `templates/` and `card.yaml` in the data volume | [guide](docs/operating.md#make-it-yours) |
| Checks | `bin/moonpool diag verify-fresh`, `bin/moonpool diag bundle`, `tick-report.py` | [guide](docs/operating.md#when-somethings-wrong) |

## Docs

| Doc | Covers |
|---|---|
| [docs/operating.md](docs/operating.md) | sizing, sign-in, joining, network, backups, worlds, updates, troubleshooting |
| [docs/mods.md](docs/mods.md) | publishing mods, the launcher, server mods |
| [docs/admin.md](docs/admin.md) | in-game admin and the admin panel |
| [docs/moonpool-console.md](docs/moonpool-console.md) | the admin panel as a mod of its own |
| [docs/map.md](docs/map.md) | the map and map pictures |
| [docs/legal.md](docs/legal.md) | the terms it runs against |
| [SECURITY.md](SECURITY.md) | what is trusted, what listens, what leaves the server, reporting |
| [.env.example](.env.example) | the settings a host normally changes; the rest are in [Diagnostic switches](docs/operating.md#diagnostic-switches) |
| [CONTRIBUTING.md](CONTRIBUTING.md) | tests and how a change lands |
| `bin/moonpool help` | every command |

## Security

| What | Fact |
|---|---|
| Port 8081 | Bound to every interface by default (`MODS_BIND`). Static files only: the join page, the mod list and mod files, and the map when on. The join page shows the hosting account's Steam ID and the lobby ID. |
| `PUBLISH_CARD=true` | Adds `/card.json` with the Discord card's contents. Player names are in it only with `SHOW_PLAYER_NAMES=true`. |
| Map (`WEB_MAP=true`) | Anyone with the link sees where each player was 15 minutes ago (`MAP_DELAY_MINUTES`). Players are numbered unless both `MAP_PLAYER_NAMES=true` and `SHOW_PLAYER_NAMES=true`. |
| Viewer, port 8080 | Controls the signed-in Steam client. Bound to `127.0.0.1` by default (`VIEWER_BIND`). It has a password, but VNC uses only its first 8 characters and the handshake is not encrypted. Do not forward this port. |
| Volumes | The data volume holds the Steam sign-in and the viewer password; the signing volume holds the mod-list key. Neither is encrypted. Every process in the game container can read both. |
| Container | Runs as one unprivileged user with all Linux capabilities dropped and `no-new-privileges`. A server mod runs as that same user and can read the secrets above. |
| Mod list | Signed with the server's key. A player's launcher saves that key on first contact and holds later lists to it, so the first connection is trusted on first use. |
| Launcher | `moonpool-setup.cmd` checks the launcher's signature against the release key before running it. The setup file itself has no signature and no Windows code signing; a GitHub build attestation is the independent check. |
| Outbound | Moonpool's own code sends nothing to its maintainers. The destinations it does contact are listed in SECURITY.md. |

Full detail, and how to report a problem privately: [SECURITY.md](SECURITY.md).

## Testing

- CI runs lint, Moonpool's own tests, a secret scan, the launcher tests on Windows, an image build and a vulnerability scan.
- CI never runs the game. No automated test hosts a world or joins one.
- A game update can stop hosting until the mod loader works on the new build ([Updates](docs/operating.md#updates)).

## Risk

- The game's EULA and the Steam Subscriber Agreement restrict modifying the game and running it with unauthorized software, bots or scripts.
- Moonpool loads a mod and automates hosting, so running it appears to conflict with both. Unknown Worlds, KRAFTON and Valve have given no permission.
- The hosting account could lose the game or face action on Steam. Host on an account you can afford to lose.

Detail: [docs/legal.md](docs/legal.md).

## Licence

- Moonpool's code is MIT licensed ([LICENSE](LICENSE)). That covers this code only, not Subnautica 2 or Steam.
- The image build and the running container download third-party components under their own licences, among them Wine and wine-tkg (LGPL 2.1 or later), UE4SS (MIT), s6-overlay (ISC), noVNC (MPL 2.0 and others) and x11vnc (GPL v2). The list, with versions and sources, is in [NOTICE](NOTICE).

Contact: [issues](https://github.com/moonpool-server/moonpool/issues) for questions, [private reporting](https://github.com/moonpool-server/moonpool/security/advisories/new) for security problems. Rights holders wanting a takedown can open an issue asking for a private contact.
