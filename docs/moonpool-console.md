# Moonpool Console

A UE4SS mod for Subnautica 2: F2 opens one search over the game's items, its console commands and its macros, with the actions each one offers. It is the admin panel that ships with [Moonpool](../README.md), released as a mod of its own. MIT licence.

## What it needs

- [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) installed for the game, in a build that has the delayed game-thread functions (`ExecuteInGameThreadWithDelay`, `LoopInGameThreadWithDelay`, `CancelDelayedAction`). Release 4.0.0 documents them; release 3.0.1 doesn't have them. Tested with experimental build v3.0.1-1190-gf673aac0, the one a Moonpool server serves, and not yet with 4.0.0. Without them the mod binds no key and says so in `UE4SS.log`.
- Cheats allowed for you: in single player, or on a host that lets you run console cheats. The mod sends the game's own cheat lines; it unlocks nothing the game wouldn't run.

## Install

Unzip `MoonpoolConsole-<version>.zip` into the game's `Subnautica2/Binaries/Win64/ue4ss/Mods`. The folder holds `enabled.txt`, so UE4SS starts it, this page as `README.md`, and `version.txt`. F2 in the world opens it.

## If F2 does nothing

The mod writes to `Subnautica2/Binaries/Win64/ue4ss/UE4SS.log`, each line led by `[MoonpoolConsole]`. A copy from a release zip logs its version there too.

| In the log | Means |
|---|---|
| no `[MoonpoolConsole]` line at all | UE4SS didn't start the mod: check the folder is `ue4ss/Mods/MoonpoolConsole` and holds `enabled.txt` |
| `this UE4SS has no ...` | this UE4SS build lacks a function the mod calls (What it needs, above) |
| `F2 shows and closes the admin palette`, and nothing after a press | you aren't in the world yet: the panel opens once you have a body there |
| `the game has no ...` or `the game did not create the panel` | a game update changed what the panel is built in; nothing shows on screen in that case |

The first press in a session shows the panel's frame while it reads the game's items and commands, then opens it.

## What it does

![The palette: a search for gold lists Gold and Gold Ingot; under them the actions Give, Spawn, Equip and Pin, who it is for, how many, and the line Enter sends](images/console.png)

| Tab | From the game |
|---|---|
| Items | every item the game's own Item, Spawn or Equip list holds, with Give, Spawn and Equip where that list holds it, sent with those lists' own commands. With nothing typed the item categories show first; Enter on one shows its items |
| Game | the game's console commands, each with its parameters. While you type a command's line the parameter you're on is marked: `Slomo  [ <NewTimeDilation: number> ]` |
| Macros | the game's own macros |
| Mine | rows you add yourself (below) |
| Recent | the last 15 lines you ran (`history.keep`), each as it was sent, with Undo where one is known |
| Pinned | the rows you pinned. They also show first on All while nothing is typed, marked `*` |
| Settings | rows that change the panel itself (below); nothing on this tab is sent to the game |

| Key | Does |
|---|---|
| typing | searches; a number before or after the name is the count (`glass 10`, `10 glass`, `glass x10`). When nothing has every word you typed, rows one letter off show instead (`titanum` finds Titanium) and the count says `closest` |
| Up, Down, PgUp, PgDn, or a click on a row | move the choice (the mouse wheel scrolls the list) |
| Up on the first row, nothing typed | puts the last line you ran in the search field |
| A double click on a row or an action | sends it, as Enter does |
| A click on a tab | shows it, with the search empty |
| A click on **How many** (1, 5, 10, 25, 100) | sets the count for that item (the next item starts at 1 again); a number you type wins. The amounts are `amounts` in `config.lua` |
| A click on **Who for** | picks the player (needs a Moonpool server, below) |
| Enter | does what the line under the list says: sends the chosen action, or the line as typed |
| Tab | steps from the list to the lines under it that the row has (its actions, **Who for**, **How many**), then back to the list. The line you're on shows its choice as `< Give >` |
| Left, Right on one of those lines | the next or previous choice on it; on the list they move in the search field as usual |
| Ctrl+E | puts the exact line in the search field to change first |
| Ctrl+Left, Ctrl+Right | from anywhere, the row's actions: Give, Spawn or Equip for an item, and Pin (Unpin on a pinned row) on every row but a category or a Settings row. Enter on Pin sends nothing |
| Ctrl+Up, Ctrl+Down | from anywhere, who an item is for: you, another player, everyone (needs a Moonpool server, below) |
| Alt+1 to Alt+9 | the tabs on screen, counted from the left |
| F1 | all key hints |
| Esc, F2 | close |

A line that sets a tag (`ToggleGlobalTag`, `AddGlobalTag`, `RemoveGlobalTag`) says under the list whether the game has that tag on. That shows in single player and when you host. On someone else's server the tag is the server's and nothing is said.

## Changing it

What is chosen is marked in its text as well as by colour: `> ` before the row, `[ ]` around the tab, the action and who it's for (`marks`).

### From the Settings tab

Enter on a row changes it at once and keeps it for the next start.

| Row | Changes | Goes from, to |
|---|---|---|
| Text larger, Text smaller | text and spacing (`scale`) | 0.75 to 2, in steps of 0.25 |
| Next theme | colours (`theme`): default (the game's own cyan and orange), high contrast, light | |
| Panel left, right, up, down | where the panel sits (`layout`) | |
| Panel wider, narrower | its width (`layout`) | |
| More see-through, Less see-through | the panel's background (`opacity`) | 0.5 to 1 |
| Read my files again | reads the two files below without a restart | keys and tabs still wait for a restart |
| Clear recent lines | empties the Recent tab | |
| Clear pins | empties the Pinned tab | |
| Shipped settings | undoes what these rows set | your own settings file is left alone |

To pin a line you typed, run it, then pin its row on Recent. Up to 30 rows can be pinned (`pins.keep`); they're kept in `console-pins.txt`.

The rows keep their values in `console-prefs.lua`. A setting your own settings file names wins over the row, and the row says so.

### From your own files

- `Scripts/config.lua` holds every setting: keys, tabs, colours, sizes, words.
- Your files are kept in `%LOCALAPPDATA%\Moonpool` when that folder exists (the Moonpool launcher makes it), else in the mod's own folder, `ue4ss/Mods/MoonpoolConsole`. `UE4SS.log` says which: `your own files are read from ...`.
- Your own changes go in `console-settings.lua` there, a file that returns only the keys to change, for example `return { key = 'F3' }`.
- Your own rows go in `console-commands.lua`, for example `return { { name = 'Daylight', line = 'DayOnly 1' } }`.
- Neither can set where the mod keeps its files or the step limit (`locked` in `config.lua`); a line that tries is refused and said at the next opening.
- Both run as Lua with no libraries, so they can't open files or run programs, and each is stopped after a million steps of Lua (`own_steps`). One built-in call that is slow by itself, such as repeating a string a billion times, is not stopped.
- A mistake in either file shows in the panel when it opens and in `UE4SS.log`, with the file's name and line: Lua that doesn't compile, a name that isn't a setting, a value of another type than the setting's, a number outside its limits (`limits`). Where one value is wrong, the file's other settings still apply.
- A change to the keys or the tabs takes a game restart. Anything else: restart, or Read my files again.
- Every word the panel shows is a setting (`text`, `words`, `kinds`, `key_words`, the tab and row labels), so your settings file can put them in another language. No translation ships with the mod. The names of items and commands are the game's.

### How it looks

The default look follows the game's menus. Each part is a setting:

| Setting | What it is | Shipped |
|---|---|---|
| `game.fonts` | the game's own fonts, found when the panel is built; if one isn't loaded the cheat panel's font is used | BeauSans SemiBold for headings, Rubik Medium for text |
| `faces` | which of those each text size is set in | title, rows, tabs and labels in the heading font |
| `caps` | tabs, actions and the labels of lines and keys in capitals | `true` |
| `shapes` | corner radius of the panel, the search line, rows and chips, and the edge of the first two | 16, 8, 8, 6 |
| `colors`, `themes` | every colour, per theme | |

The orange of the chosen row is darker than the game's so white text on it keeps a contrast of 4.5 to 1.

## What it doesn't do

| Not there | Why |
|---|---|
| A command's own values by mouse | A row, its action, the amount and the player can all be clicked. A command that takes a value of its own (`Slomo 0.5`) still needs the value typed. |
| Controller | UE4SS gives a mod keyboard and mouse keys only. Steam Input can send a keyboard key from a controller button, so F2, Enter, Esc and the arrows can be put on buttons there; that isn't tested here. |
| Reading the panel aloud | The game has no screen reader support for a mod to use, and this mod doesn't start other programs. |
| Descriptions of the game's commands | The game ships none. The panel shows each command's name and parameters as the game has them. |
| Undo for an item you gave | None of the game's Remove commands is for items. Undo is offered only for the lines `opposites` in `config.lua` lists. |
| Item icons | The game holds each icon as a reference to a file it loads when it needs it. Showing them would mean loading every icon, which the panel doesn't do. |
| The game's answer to a line it refuses | The game says so in its own card at the left (`[Cheat] Item type '…' was not found.`). It is dimmed while the panel is open. The panel doesn't copy it: the hooks I tried for that were in the build that crashed while a world loaded. |
| Hiding the game's feedback form | F8 is the game's own key for that form. This mod doesn't open or close it. |
| The UE4SS 3.0.1 release | It lacks the delayed game-thread functions (What it needs, above). |
| A check for a newer version | The mod makes no network calls. `UE4SS.log` names the version you have. |
| Anything on screen at the game's menu, or after a game update breaks the panel | The panel is built inside the game's own cheat panel, which exists only in the world. The log says what is wrong (If F2 does nothing, above). |
| Dragging the panel with the mouse | The Settings tab moves and sizes it. |

## On a Moonpool server

A Moonpool server publishes this mod to its players with its own command list written in, which adds:
- a Server tab with the server's console commands;
- the server's answer to a command, shown in the panel;
- items for another player or everyone, run as them by the server. A line for everyone goes on a second Enter within 5 seconds (`confirm_s`).
- `@` and the start of a player's name in the search picks who it's for (`gold 5 @jo`). The Who for line wraps and has 18 places (`max_targets`), so each player can be clicked; with more players it counts the ones it leaves out, and `@name` still reaches them. A start no player has, or that two share, sends nothing and says so.
- The server is told who by the first word of the name. When that word is another player's whole name, or the start of one, nothing is sent and the panel says so.

What runs where:
- **Checked by the server.** Every line that reaches a Moonpool server: game cheats, the lines a macro sends, server commands. Its cheat gate drops each one from anyone who isn't one of its admins ([docs/admin.md](admin.md)).
- **Not checked by the server.** A row of your own marked `local_run`, which runs in the game's console on your PC only.
- **The command list.** The server's `host-commands.lua` runs as Lua with no libraries, like your own files. The server sends the whole mod, so this file doesn't widen what a server can put on your PC.

Without a Moonpool server the Server tab and the Who for line stay hidden.

The server's own hosting account is never on the Who for line: the game doesn't count it as a player.

Not tried in a game yet: more than two players at once, and the rule for names that share a first word. Those are covered by the mod's specs only.
