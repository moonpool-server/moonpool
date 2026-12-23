-- Settings for the admin palette. Data only: edit and restart the game. A player's own changes go in
-- own_settings (below), a file that returns only the keys to change.
return {
  -- The key that shows the palette and, pressed again, closes it (a name from UE4SS's Key table).
  key = 'F2',
  -- After a press of the key, further presses are ignored for this long.
  toggle_gap_ms = 500,
  -- The first opening reads the game's items and its functions this many per frame, with this long
  -- between its steps.
  items_per_step = 40,
  functions_per_step = 2000,
  step_gap_ms = 10,
  -- What this mod calls in UE4SS that not every UE4SS has: without one of them no key is bound and
  -- the log says which. since: the first UE4SS release whose documentation lists them all.
  ue4ss = { since = '4.0.0', needs = { 'ExecuteInGameThread', 'ExecuteInGameThreadWithDelay',
    'LoopInGameThreadWithDelay', 'CancelDelayedAction', 'RegisterKeyBind', 'RegisterHook',
    'StaticFindObject', 'StaticConstructObject', 'FindAllOf', 'FindObjects', 'FindFirstOf', 'FText', 'Key',
    'ModifierKey' } },
  -- Keys while the palette shows: back closes it; up and down move the choice; run sends the chosen
  -- row's action at once (or, when nothing matches, the typed line); edit_key puts the exact line it
  -- would send into the search line instead, to change before Enter; action_keys (with action_modifier)
  -- step through a row's actions (Give, Spawn, Equip).
  back_key = 'ESCAPE',
  nav = { UP_ARROW = -1, DOWN_ARROW = 1 },
  run_key = 'RETURN',
  -- Not Shift+Tab: that is Steam's overlay.
  edit_key = 'E',
  edit_modifier = 'CONTROL',
  -- walk_key steps from the list to the lines under it that the chosen row has (its actions, who it is
  -- for, how many) and back to the list; on one of those lines line_keys change it.
  walk_key = 'TAB',
  line_keys = { LEFT_ARROW = -1, RIGHT_ARROW = 1 },
  action_keys = { LEFT_ARROW = -1, RIGHT_ARROW = 1 },
  -- With action_modifier: who an item is for (the player, another player, everyone).
  target_keys = { UP_ARROW = -1, DOWN_ARROW = 1 },
  action_modifier = 'CONTROL',
  -- Page keys move the choice a page of rows (page_rows) at a time.
  page_keys = { PAGE_UP = -1, PAGE_DOWN = 1 },
  page_rows = 7,
  -- A row's actions show under the list, at most this many (an item has Give, Spawn, Equip and Pin).
  max_actions = 6,
  -- The mouse picks a tab, a row or an action with click_key; a second click on the same row or action
  -- within double_click_s seconds sends it, as Enter does.
  click_key = 'LEFT_MOUSE_BUTTON',
  double_click_s = 0.6,
  -- What is under the mouse is known once the button is up: asked every click_wait_ms, click_tries times.
  click_wait_ms = 30,
  click_tries = 25,
  -- Alt and a number shows that one of the tabs on screen (1 is the first); plain digits stay in the
  -- search, as its count.
  tab_number_keys = { 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE' },
  tab_number_modifier = 'ALT',
  -- The word the server's console listens for (signal_word in the server's console.json). The
  -- server's own word, from host-commands.lua, is used when that file is there.
  word = 'mp',
  -- A call into the game that fails is tried again up to this many times; a call that needed more than
  -- one try is logged once, so the number can be set from what this build does.
  tries = 3,
  -- How often the search line is read while the palette shows. Nothing runs while it is hidden.
  read_ms = 100,
  -- Where the palette sits, as shares of the screen: from left to right, hanging from top.
  layout = { left = 0.33, right = 0.67, top = 0.16 },
  -- Text and spacing are multiplied by scale. theme picks the colours (themes, below). opacity is how
  -- solid the panel's background is.
  scale = 1,
  theme = 'default',
  opacity = 1,
  -- What each of those may be: lowest and highest for a number, the words for a text. A value outside
  -- them, in a player's file too, is left out and said in the palette.
  limits = { scale = { 0.75, 2 }, opacity = { 0.5, 1 }, theme = { 'default', 'contrast', 'light' },
    ['layout.left'] = { 0, 0.45 }, ['layout.right'] = { 0.55, 1 }, ['layout.top'] = { 0, 0.6 } },
  -- The results scroll in a list at most list_height tall (screen units before scaling); at most
  -- max_rows of them are kept, the best first. answer_lines: lines of a server answer shown.
  list_height = 420,
  max_rows = 60,
  answer_lines = 4,
  -- Colours (R, G, B, A from 0 to 1) and text sizes.
  -- The default theme uses the colours of the game's own menus: cyan titles, white text, orange for
  -- what is chosen, dark panels with a faint cyan edge.
  colors = {
    surface = { R = 0.004, G = 0.03, B = 0.045, A = 1.0 },
    field = { R = 0.0, G = 0.012, B = 0.02, A = 1.0 },
    chosen = { R = 0.45, G = 0.1, B = 0.01, A = 1.0 },
    row = { R = 0, G = 0, B = 0, A = 0 },
    text = { R = 0.93, G = 0.991, B = 1.0, A = 1.0 },
    muted = { R = 0.546, G = 0.905, B = 1.0, A = 1.0 },
    dim = { R = 0.4, G = 0.62, B = 0.7, A = 1.0 },
    accent = { R = 0.287, G = 0.863, B = 0.982, A = 1.0 },
    amber = { R = 1.0, G = 0.558, B = 0.216, A = 1.0 },
    failed = { R = 1.0, G = 0.3, B = 0.25, A = 1.0 },
    key = { R = 0.02, G = 0.1, B = 0.14, A = 1.0 },
    edge = { R = 0.287, G = 0.863, B = 0.982, A = 0.35 },
  },
  -- Tabs, actions and the labels of lines and keys are drawn in capitals, as the game's own are.
  caps = true,
  -- Which of the game's fonts (game.fonts) each text size is set in.
  faces = { title = 'heading', row = 'heading', small = 'heading', field = 'body', detail = 'body' },
  -- How the panel and its parts are drawn: a corner radius (screen units before scaling), and for an
  -- outline its colour and width.
  shapes = {
    frame = { radius = 16, outline = 'edge', width = 1.5 },
    field = { radius = 8, outline = 'edge', width = 1 },
    row = { radius = 8 },
    chip = { radius = 6 },
  },
  -- The other themes: each colour it names takes the place of the one above.
  themes = {
    contrast = {
      surface = { R = 0, G = 0, B = 0, A = 1.0 }, field = { R = 0.03, G = 0.03, B = 0.03, A = 1.0 },
      chosen = { R = 0, G = 0.05, B = 0.5, A = 1.0 }, text = { R = 1, G = 1, B = 1, A = 1.0 },
      muted = { R = 0.8, G = 0.8, B = 0.8, A = 1.0 }, dim = { R = 0.7, G = 0.7, B = 0.7, A = 1.0 },
      accent = { R = 1, G = 1, B = 0.2, A = 1.0 }, amber = { R = 1, G = 0.8, B = 0.1, A = 1.0 },
      failed = { R = 1, G = 0.55, B = 0.5, A = 1.0 }, key = { R = 0.05, G = 0.05, B = 0.05, A = 1.0 },
      edge = { R = 1, G = 1, B = 1, A = 1.0 },
    },
    light = {
      surface = { R = 0.9, G = 0.92, B = 0.95, A = 1.0 }, field = { R = 1, G = 1, B = 1, A = 1.0 },
      chosen = { R = 0.55, G = 0.75, B = 0.9, A = 1.0 }, text = { R = 0.01, G = 0.02, B = 0.04, A = 1.0 },
      muted = { R = 0.1, G = 0.13, B = 0.17, A = 1.0 }, dim = { R = 0.12, G = 0.15, B = 0.18, A = 1.0 },
      accent = { R = 0, G = 0.12, B = 0.3, A = 1.0 }, amber = { R = 0.3, G = 0.1, B = 0, A = 1.0 },
      failed = { R = 0.45, G = 0, B = 0, A = 1.0 }, key = { R = 0.75, G = 0.8, B = 0.86, A = 1.0 },
      edge = { R = 0.01, G = 0.02, B = 0.04, A = 1.0 },
    },
  },
  -- What is chosen is marked in its text too, so colour is not the only sign of it: the row, the tab,
  -- the action, who it is for. {label} is the text as it is otherwise.
  marks = { row = '> {label}', tab = '[{label}]', action = '[{label}]', target = '[{label}]',
    walked = '< {label} >',  -- the chosen one on the line Tab is on: Left and Right change it
    pinned = '* {label}' },
  sizes = { title = 18, field = 22, row = 19, detail = 13, small = 14 },
  padding = 14,
  -- The tabs, in order: a label and the kind of row it shows (nil: all; pinned: the pinned rows).
  tabs = { { label = 'All' }, { label = 'Items', kind = 'item' }, { label = 'Server', kind = 'server' },
    { label = 'Game', kind = 'command' }, { label = 'Macros', kind = 'macro' },
    { label = 'Mine', kind = 'own' }, { label = 'Recent', kind = 'recent' }, { label = 'Pinned', pinned = true },
    { label = 'Settings', kind = 'setting' } },
  -- The Settings rows. change: the settings a row moves, { path, step } each (a text with no step
  -- takes the next of its words in limits); what they set is kept in own_prefs and applies at once.
  -- act: one of the things the palette does itself. Nothing here is sent to the game.
  settings = {
    { name = 'Text larger', detail = 'text and spacing', change = { { 'scale', 0.25 } } },
    { name = 'Text smaller', detail = 'text and spacing', change = { { 'scale', -0.25 } } },
    { name = 'Next theme', detail = 'default, high contrast, light', change = { { 'theme' } } },
    { name = 'Panel left', detail = 'position', change = { { 'layout.left', -0.03 }, { 'layout.right', -0.03 } } },
    { name = 'Panel right', detail = 'position', change = { { 'layout.left', 0.03 }, { 'layout.right', 0.03 } } },
    { name = 'Panel up', detail = 'position', change = { { 'layout.top', -0.04 } } },
    { name = 'Panel down', detail = 'position', change = { { 'layout.top', 0.04 } } },
    { name = 'Panel wider', detail = 'size', change = { { 'layout.left', -0.03 }, { 'layout.right', 0.03 } } },
    { name = 'Panel narrower', detail = 'size', change = { { 'layout.left', 0.03 }, { 'layout.right', -0.03 } } },
    { name = 'More see-through', detail = 'background', change = { { 'opacity', -0.1 } } },
    { name = 'Less see-through', detail = 'background', change = { { 'opacity', 0.1 } } },
    { name = 'Read my files again', detail = 'console-settings.lua and console-commands.lua', act = 'read_again' },
    { name = 'Clear recent lines', detail = 'the Recent tab', act = 'clear_recent' },
    { name = 'Clear pins', detail = 'the Pinned tab', act = 'clear_pins' },
    { name = 'Shipped settings', detail = 'undoes what these rows set', act = 'shipped' },
  },
  -- Settings a player's own file cannot set: where the mod's files are, and how far a file's Lua runs.
  locked = { 'home', 'write_test', 'own_prefs', 'own_settings', 'own_commands', 'own_steps', 'host_commands',
    'host_protocol', 'history.file', 'history.line_max', 'pins.file', 'pins.read_max', 'locked', 'limits' },
  -- Settings that are used once, when the game starts (the keys) or when the palette is built: a
  -- change to one in a player's file waits for the next start of the game.
  fixed = { 'key', 'back_key', 'nav', 'run_key', 'edit_key', 'edit_modifier', 'walk_key', 'line_keys', 'caps',
    'action_keys', 'target_keys', 'action_modifier',
    'page_keys', 'click_key', 'tab_number_keys', 'tab_number_modifier', 'keys_key', 'answers', 'tabs', 'hints',
    'max_rows', 'max_targets', 'amounts', 'max_actions', 'pins', 'history', 'game', 'ue4ss', 'home', 'write_test',
    'own_prefs', 'own_settings', 'fixed',
    'limits', 'trace', 'words', 'kinds' },
  -- The game's macros come from its own Macro list (game.lists.macro), run here by that list's own
  -- command, which sends their lines to the server one by one; the server checks each. This list is
  -- used only when the game's cannot be read.
  macros = {
    { name = 'Base Pack', detail = 'gives items' }, { name = 'Equipment Pack', detail = 'gives items' },
    { name = 'Starting Items', detail = 'gives items' },
    { name = 'QuickNav', detail = 'no fog, speed, fast swim; day frozen at noon for the world' },
    { name = 'Superman', detail = 'god, fast build, unlock all, invisible, fast swim' },
    { name = 'SculptDebug', detail = 'habitat builder, god, free build, unlimited power' },
  },
  run_macro = 'RunMacro {id}',
  -- Lines that set a tag (the tag captured). Where this PC runs the world (single player, or hosting),
  -- the preview of such a line says whether the game has the tag on; on someone else's server it says
  -- nothing, since the tag is the server's.
  tag_lines = { '^ToggleGlobalTag (%S+)$', '^AddGlobalTag (%S+)$', '^RemoveGlobalTag (%S+)$' },
  -- What undoes a line: { Lua pattern over the line sent, the line that undoes it } with %1.. for the
  -- pattern's captures and {word} for the server's word. A row run before offers Undo when one applies.
  -- Toggles undo by running again; an item given cannot be taken back, so it offers none.
  opposites = {
    { '^Spawn ', '{word} undo' },
    { '^%S+ tag (%S+)$', '{word} untag %1' }, { '^%S+ untag (%S+)$', '{word} tag %1' },
    { '^AddGlobalTag (%S+)$', 'RemoveGlobalTag %1' }, { '^RemoveGlobalTag (%S+)$', 'AddGlobalTag %1' },
    { '^FreezeTime', 'UnfreezeTime' }, { '^UnfreezeTime', 'FreezeTime' },
    { '^DayOnly 1', 'DayOnly 0' }, { '^DayOnly 0', 'DayOnly 1' },
    { '^RunMacro QuickNav', 'NormalNav' }, { '^RunMacro Superman', '{word} normal' },
    { '^RunMacro SculptDebug', '{word} normal' },
    { '^(God)$', '%1' }, { '^(Fly)$', '%1' }, { '^(NoClip)$', '%1' }, { '^(Invisible)$', '%1' },
    { '^(FreeBuild)$', '%1' }, { '^(FastSwim)$', '%1' }, { '^(UnlimitedPower)$', '%1' },
  },
  -- The actions an item row offers come from the game's own cheat lists: each list's command ("Item {0}
  -- 1") is the action's line, and an item gets the action only if that list holds it (so a Tadpole,
  -- which the Item list leaves out, only spawns). label: the action's name; list: which of the game's
  -- lists (game.lists below). A number before or after the search ("glass 10", "10 glass", "glass x10") is the count.
  -- item_actions is used only when the game's lists cannot be read; then Equip is offered where the
  -- game calls an item equippable.
  list_actions = { { label = 'Give', list = 'item' }, { label = 'Spawn', list = 'spawn' },
    { label = 'Equip', list = 'equip' } },
  item_actions = {
    { label = 'Give', line = 'Item {id} {count}' },
    { label = 'Spawn', line = 'Spawn {id} {count}' },
    { label = 'Equip', line = 'Equip {id}', equippable = true },
  },
  -- Items the game itself calls unpublished, or whose name marks them unfinished, are left out unless
  -- show_unpublished is true. category: the item's folder in the game's data, a Lua pattern.
  items = { show_unpublished = false, category = '/ItemType/([%w_]+)/', hidden_categories = { 'Deprecated' },
    unfinished = { '^%[DEPRECATED', '^%[PLACEHOLDER', '^%[PH%]', '^%[TEST' } },
  -- The key hints along the bottom: a word and the key in a box. A {name} in key is the key that
  -- setting names, as set here or in a player's own settings; {tabs} is how many tabs are on screen.
  -- core: shown always; the rest only after keys_key (F1). needs: shown only when its keys do something,
  -- 'targets' with another player to pick, 'tabs' with more than one tab on screen.
  keys_key = 'F1',
  hints = { { label = 'Send', key = '{run_key}, double click', core = true },
    { label = 'Next line', key = '{walk_key}', core = true },
    { label = 'Change it', key = '{line_keys}', core = true },
    { label = 'Edit first', key = '{edit_modifier}+{edit_key}' },
    { label = 'Action', key = '{action_modifier}+{action_keys}' },
    { label = 'For', key = '{action_modifier}+{target_keys}', needs = 'targets' },
    { label = 'Tabs', key = '{tab_number_modifier} 1-{tabs}', needs = 'tabs' },
    { label = 'Page', key = '{page_keys}' }, { label = 'Close', key = '{back_key}', core = true },
    { label = 'Keys', key = '{keys_key}', core = true } },
  -- Who an item, or a server command marked per_player (heal), is for: the player, another player in
  -- the game, or everyone. The For line wraps and has max_targets places; with more players it says how many it
  -- leaves out, and @ with the start of a name in the search picks any of them ("gold 5 @jo"). For
  -- someone else the chosen action's own line is run as them by the server's console (for_others:
  -- {word}, {who}, {line}), so Spawn spawns at each one's own place. everyone_word is the server's
  -- word for all players.
  max_targets = 18,
  -- The amounts an item's amount line offers to click; any other number is typed (gold 37).
  amounts = { 1, 5, 10, 25, 100 },
  for_others = '{word} @{who} {line}',
  everyone_word = 'all',
  -- A line for everyone goes on a second Enter within confirm_s seconds.
  confirm_s = 5,
  -- Words the palette shows: on a row's actions (words), for a game command's parameters by their
  -- kind in the game (kinds; another kind shows by its own name), for keys in the hints (key_words;
  -- another key shows by its UE4SS name), and the rest (text). The game's own names, an item's or a
  -- command's, are the game's.
  words = { run = 'Run', undo = 'Undo', change = 'Change', pin = 'Pin', unpin = 'Unpin', show = 'Show' },
  kinds = { StrProperty = 'text', NameProperty = 'name', TextProperty = 'text', IntProperty = 'number',
    FloatProperty = 'number', DoubleProperty = 'number', BoolProperty = '0 or 1' },
  key_words = { RETURN = 'Enter', ESCAPE = 'Esc', TAB = 'Tab', CONTROL = 'Ctrl', ALT = 'Alt', SHIFT = 'Shift',
    LEFT_ARROW = 'Left', RIGHT_ARROW = 'Right', UP_ARROW = 'Up', DOWN_ARROW = 'Down',
    PAGE_UP = 'PgUp', PAGE_DOWN = 'PgDn' },
  text = {
    title = 'MOONPOOL',
    preview = 'Enter sends: {line}',
    tag_on = '    · on now',
    tag_off = '    · not on now',
    for_label = 'Who for:',
    amount_label = 'How many:',
    me = 'Me',
    everyone = 'Everyone',
    more_targets = '+{count} more: type @name',
    nobody_named = "no player's name starts with {name}",
    several_named = 'more than one player starts with {name}: type more of the name',
    unclear_named = "the server takes the first word of a name, and {name}'s could mean someone else: not sent",
    locked = '{name} cannot be set in this file',
    found = '{count} results',
    found_one = '1 result',
    found_more = '{shown} of {count} results',
    found_near = 'no exact match; closest: {count}',
    -- In a command's signature while its line is typed: the parameter being typed.
    param_now = '[ {param} ]',
    sent = 'Sent: {line}',
    confirm = 'Enter again to send to everyone: {line}',
    undo = 'Sent: {line}    Undo: {undo}',
    needs = 'Needs {arg}: Enter puts the line in the search to finish',
    missing = '{arg} is needed: type it and press Enter',
    reading = "Reading the game's items and commands…",
    pin_preview = 'Enter pins this row: it shows first, and on the Pinned tab',
    unpin_preview = 'Enter takes the pin off this row',
    pinned = 'Pinned: {name}',
    unpinned = 'Unpinned: {name}',
    pins_full = '{max} rows are pinned already: unpin one first',
    pins_cleared = 'Pins cleared',
    pinned_detail = 'pinned line',
    fill_preview = "Enter shows this category's items",
    category_detail = 'category · items: {count}',
    setting_now = 'Enter changes it. Now: {value}',
    setting_held = 'Now: {value}, set in {file}: change it there',
    setting_set = '{name}: now {value}',
    setting_edge = 'It is as far as it goes',
    not_kept = 'Changed, but {file} could not be written: it will not last',
    read_again = 'Read again',
    read_waits = 'Read again. A change to the keys or the tabs waits for the next start of the game',
    cleared = 'Recent lines cleared',
    shipped = 'Back to the shipped settings',
    prefs_note = 'Written by the Settings tab of Moonpool Console. Your own changes go in console-settings.lua.',
    problems = 'Not read (fix the file and restart the game):',
    looking = 'Looking at {name}, {x} {y} {z} m',
    game_detail = "the game's command",
    recent_detail = 'run before',
  },
  -- Where the files below are kept: home under %LOCALAPPDATA% (the launcher's folder, which its
  -- uninstall removes) when that folder is there, else this mod's own folder. write_test: the file
  -- made and removed to find out.
  home = '\\Moonpool',
  write_test = '\\console-write-test.tmp',
  -- The lines run from the palette, newest first (at most keep).
  history = { file = '\\console-recent.txt', keep = 15, line_max = 400 },
  -- The pinned rows, by their keys, in the order they were pinned (at most keep).
  pins = { file = '\\console-pins.txt', keep = 30, read_max = 16384 },
  -- What the Settings rows set: written by the palette, read like a player's own settings but before
  -- them, so the player's file wins.
  own_prefs = '\\console-prefs.lua',
  -- A player's own changes to any setting here, if that file exists: a Lua file that returns a table
  -- with only the keys to change, e.g. return { key = 'F3', layout = { top = 0.1 } }. A name that is
  -- not a setting, or a value of another type than the one here, is left out and said in the palette.
  own_settings = '\\console-settings.lua',
  -- A player's own rows, if that file exists: a Lua file run with no libraries that returns a list of
  -- rows shaped like the built-in ones (catalog.lua, own), shown under Mine and in every search, e.g.
  --   return { { name = 'Daylight', line = 'DayOnly 1' },
  --     { name = 'Night shift', args = { { name = 'hour', default = '22' } },
  --       actions = { { label = 'Start', line = 'SetTimeOfDay {hour}' },
  --                   { label = 'Stop', line = 'UnfreezeTime' } } } }
  -- Rows for everyone on a server belong in the server's console.json instead: its commands reach this
  -- palette through host-commands.lua.
  own_commands = '\\console-commands.lua',
  -- Each of these files is stopped after own_steps steps of Lua, so one that never finishes ends.
  own_steps = 1000000,
  -- The server's commands, written into this mod by the server when it publishes it, in the form
  -- host_protocol names (HOST_COMMANDS_PROTOCOL in publish-mods.py); a file in another form is not used.
  host_commands = 'host-commands.lua',
  host_protocol = 1,
  -- The server's answers, read from the game's notification as it arrives (header and text only).
  -- Off: the answer shows only as the game's own card.
  answers = true,
  -- What closing also closes, through the game's own commands: its diagnostic windows.
  close_commands = { 'CloseDiag' },
  -- After the palette closes: what the world needs back, each with the game's function that says it
  -- is still held and the one that lets it go.
  give_back = {
    { name = 'mouse look', held = '/Script/Engine.Controller:IsLookInputIgnored',
      release = '/Script/Engine.Controller:ResetIgnoreLookInput' },
    { name = 'movement', held = '/Script/Engine.Controller:IsMoveInputIgnored',
      release = '/Script/Engine.Controller:ResetIgnoreMoveInput' },
  },
  -- What this mod says in UE4SS.log.
  log = {
    tag = '[MoonpoolConsole] ',
    ready = '{key} shows and closes the admin palette',
    version = 'version {version}',
    files = 'your own files are read from {folder}',
    no_ue4ss = 'this UE4SS has no {what}, so the palette is off; UE4SS {since} or newer has it',
    bad_key = 'config.lua names a key UE4SS does not know: {key}',
    failed = '{what} failed {tries} times: {error}',
    retried = '{what} needed {tries} tries',
    missing = 'the game has no {what}',
    not_made = 'the game did not create the panel',
    no_part = 'the palette is off: {what}',
    error = 'the palette could not be shown or closed: {error}',
    cursor = 'the mouse cursor was taken back by the game; shown again',
    gave_back = '{what} was still held after the palette closed; handed back to the game',
    entries = '{items} items, {game} game commands, {server} server commands, {own} own rows, '
      .. '{macros} macros from {from}',
    prepared = 'rows read in {ms} ms over {steps} frames, longest {longest} ms',
    no_commands = 'no game command was found, so the Game tab is not shown',
    no_lists = "the game's item lists could not be read; items offer the actions in item_actions",
    no_answers = 'server answers show only as the game card: {error}',
    own_bad = 'not read: {error}',
    host_protocol = "the server's command list is in form {got}; this palette reads form {want}. "
      .. 'The Server tab is off',
    timing = '{what} took {ms} ms',
    key = 'key: {what}',
  },
  trace = false,              -- true: log each key the palette acts on, and how long opening and searching take
  -- The game's own names this mod uses. They change only when the game does.
  game = {
    -- The game's cheat panel is the palette's shell: its parts are hidden and the palette is built
    -- in its place, so the game's own menu handling (focus, Esc, input) still applies.
    panel = '/Game/Blueprints/UI/Cheat/WBP_CheatInput.WBP_CheatInput_C',
    panel_class = 'WBP_CheatInput_C',
    font_from = 'Input',                -- the label whose font is used when the game's fonts are not found
    -- The fonts of the game's menus: headings and buttons, and running text.
    fonts = {
      heading = '/Game/Fonts/Fonts_New/BeauSans/PFBEAUSANSPRO-SEMIBOLD_Font.PFBEAUSANSPRO-SEMIBOLD_Font',
      body = '/Game/Fonts/Fonts_New/Rubik/Rubik-Medium_Font.Rubik-Medium_Font',
    },
    typeface = 'Default',
    border_brush = 'Background',
    set_transform = '/Script/UMG.TextBlock:SetTextTransformPolicy',
    to_upper = 2,                       -- ETextTransformPolicy::ToUpper
    set_brush = '/Script/UMG.Border:SetBrush',
    rounded_box = 4,                    -- ESlateBrushDrawType::RoundedBox
    fixed_radius = 0,                   -- ESlateBrushRoundingType::FixedRadius
    clear = { R = 0, G = 0, B = 0, A = 0 },
    controller = 'SN2PlayerController', -- the player in the world; the menus have a controller of their own
    server_cheat = 'SN2PlayerController:ServerCheat', -- named when sending a line fails
    template_prefix = 'Default__',      -- a class's own template object, never a live one
    widgets = '/Script/UMG.Default__WidgetBlueprintLibrary',
    system = '/Script/Engine.Default__KismetSystemLibrary',
    tree = 'WidgetTree',
    root = 'RootWidget',
    canvas = '/Script/UMG.CanvasPanel',
    add_to_canvas = '/Script/UMG.CanvasPanel:AddChildToCanvas',
    child_count = '/Script/UMG.PanelWidget:GetChildrenCount',
    child_at = '/Script/UMG.PanelWidget:GetChildAt',
    add_child = '/Script/UMG.PanelWidget:AddChild',
    vertical = '/Script/UMG.VerticalBox',
    horizontal = '/Script/UMG.HorizontalBox',
    wrap_box = '/Script/UMG.WrapBox',
    border = '/Script/UMG.Border',
    text_block = '/Script/UMG.TextBlock',
    textbox_class = '/Script/UMG.EditableText',
    set_content = '/Script/UMG.ContentWidget:SetContent',
    set_text = '/Script/UMG.TextBlock:SetText',
    set_font = '/Script/UMG.TextBlock:SetFont',
    set_text_color = '/Script/UMG.TextBlock:SetColorAndOpacity',
    set_brush_color = '/Script/UMG.Border:SetBrushColor',
    set_border_padding = '/Script/UMG.Border:SetPadding',
    set_slot_padding_v = '/Script/UMG.VerticalBoxSlot:SetPadding',
    set_slot_padding_h = '/Script/UMG.HorizontalBoxSlot:SetPadding',
    set_slot_padding_w = '/Script/UMG.WrapBoxSlot:SetPadding',
    textbox_get = '/Script/UMG.EditableText:GetText',
    textbox_set = '/Script/UMG.EditableText:SetText',
    textbox_font = '/Script/UMG.EditableText:SetFont',
    textbox_style = 'WidgetStyle',
    style_color = 'ColorAndOpacity',
    white = { R = 1, G = 1, B = 1, A = 1 },
    set_content_color = '/Script/UMG.Border:SetContentColorAndOpacity',
    has_authority = '/Script/Engine.Actor:HasAuthority',
    cheat_manager = 'CheatManager',
    has_tag = 'HasGlobalTag',
    label_font = 'Font',
    set_visibility = '/Script/UMG.Widget:SetVisibility',
    has_focus = '/Script/UMG.Widget:HasKeyboardFocus',
    is_hovered = '/Script/UMG.Widget:IsHovered',
    size_box = '/Script/UMG.SizeBox',
    set_max_height = '/Script/UMG.SizeBox:SetMaxDesiredHeight',
    scroll_box = '/Script/UMG.ScrollBox',
    scroll_into_view = '/Script/UMG.ScrollBox:ScrollWidgetIntoView',
    scroll_to_start = '/Script/UMG.ScrollBox:ScrollToStart',
    set_wrap = '/Script/UMG.TextBlock:SetAutoWrapText',
    keyboard_focus = '/Script/UMG.Widget:SetKeyboardFocus',
    set_anchors = '/Script/UMG.CanvasPanelSlot:SetAnchors',
    set_alignment = '/Script/UMG.CanvasPanelSlot:SetAlignment',
    set_auto_size = '/Script/UMG.CanvasPanelSlot:SetAutoSize',
    set_offsets = '/Script/UMG.CanvasPanelSlot:SetOffsets',
    set_z = '/Script/UMG.CanvasPanelSlot:SetZOrder',
    function_class = 'Function',         -- every function of the game's
    cheat_owner = 'CheatManager',        -- in the name of each class whose functions are its commands
    item_class = 'UWEItemType',
    item_label = 'Name',
    item_category = 'Category',          -- an item's category tag, its name in tag_name
    tag_name = 'TagName',
    is_published = '/Script/UWEAssetRegistry.UWEPrimaryDataAssetBase:IsPublished',
    is_equippable = '/Script/UWEInventory.UWEItemType:IsEquippable',
    -- The server's answer arrives as the game's notification, on this player's own component.
    notify = '/Script/UWENotifications.UWENotificationComponent:ClientNotify',
    -- What the player looks at: the controller's interaction component and its selected target.
    interact = 'InteractComp',
    target = '/Script/UWEInteract.UWEInteractComponent:GetSelectedTargetActor',
    location = '/Script/Engine.Actor:K2_GetActorLocation',
    -- The cheat panel's own lists: the button that opens each and the panel's handler for its click,
    -- which fills the list's view model (list_model) with the items it holds (each a list_item with
    -- its data name in list_id). hide_list is the game's command that closes the open list.
    -- (list_handler with the button's name and the handler's number in the panel's graph).
    lists = { item = { button = 'ItemButton', event = 0 }, spawn = { button = 'SpawnButton', event = 4 },
      equip = { button = 'EquipButton', event = 2 }, macro = { button = 'MacroButton', event = 1 } },
    list_handler = 'BndEvt__WBP_CheatInput_{button}_K2Node_ComponentBoundEvent_{event}'
      .. '_CommonButtonBaseClicked__DelegateSignature',
    list_model = 'SN2CheatListViewModel',
    list_command = 'ConsoleCommand',
    list_items = 'Items',
    list_id = 'Context',
    list_title = 'Title',
    game_state = 'GameStateBase',        -- the game's player list (player_array), each a name
    player_array = 'PlayerArray',
    player_name = 'PlayerNamePrivate',
    hide_list = 'HideModal',
    list_widget = 'WBP_CheatListSelector_C',  -- the list on screen
    is_activated = '/Script/CommonUI.CommonActivatableWidget:IsActivated',
    activate = '/Script/CommonUI.CommonActivatableWidget:ActivateWidget',
    deactivate = '/Script/CommonUI.CommonActivatableWidget:DeactivateWidget',
    -- ESlateVisibility: the shell takes clicks only on its own parts (SelfHitTestInvisible).
    shown = 4,
    -- A tab, row or action takes the mouse (Visible): borders and other containers start out letting
    -- it through to what is under them, and are then never hovered.
    clickable = 0,
    hidden = 2,      -- not drawn, but keeps its space
    collapsed = 1,   -- not drawn and takes no space
    layer = 1000,                       -- above the game's own screens
  },
}
