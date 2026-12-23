-- Tests for client-mods/MoonpoolConsole/Scripts/route.lua with the shipped config.lua.
--   lua5.4 tests/lua/console_client_spec.lua   (from the repository root)
local DIR = 'client-mods/MoonpoolConsole/Scripts/'
local route = dofile(DIR .. 'route.lua')
local cfg = dofile(DIR .. 'config.lua')

local failures = 0
local function check(cond, what)
  if cond then print('ok ' .. what) else failures = failures + 1; print('not ok ' .. what) end
end

local known = { healme = true, give = true }
local where, text = route.route('HealMe', known, 'mp')
check(where == route.GAME and text == nil, 'a game command is left to the game, whatever its case')
where, text = route.route('who', known, 'mp')
check(where == route.CONSOLE and text == 'mp who', 'another word goes to the console, led by its word')
where, text = route.route('  g tit 10', known, 'mp')
check(where == route.CONSOLE and text == 'mp   g tit 10', 'the typed line is sent as typed after the word')
where, text = route.route('MP who', known, 'mp')
check(where == route.CONSOLE and text == 'MP who', 'a line that already starts with the word is not given it twice')
check(route.route('', known, 'mp') == nil and route.route('   ', known, 'mp') == nil, 'an empty line goes nowhere')
where, text = route.route('HealMe', nil, 'mp')
check(where == route.CONSOLE and text == 'mp HealMe', 'with no command list every line goes to the console')

check(route.fill('{what} failed {tries} times', { what = 'x', tries = 3 }) == 'x failed 3 times',
  'a message is filled in')
for key, message in pairs(cfg.log) do
  check(type(message) == 'string' and message ~= '', 'the message ' .. key .. ' has words')
end
for key, name in pairs(cfg.game) do
  check(name ~= nil and name ~= '', 'the game name ' .. key .. ' is set')
end

check(type(cfg.back_key) == 'string' and cfg.back_key ~= cfg.key, 'stepping back has a key of its own')
check(cfg.toggle_gap_ms >= 100, 'a double press of the key is ignored')
check(cfg.double_click_s > 0 and cfg.double_click_s <= 1, 'a double click has a window')

-- A click while the button is still down finds nothing under the mouse: click() itself, as shipped,
-- is run against a mouse that answers on the third look.
do
  local f = assert(io.open('client-mods/MoonpoolConsole/Scripts/palette.lua')); local source = f:read('a'); f:close()
  local body = assert(source:match('(local function click%(tries, mine%).-\nend)\n'), 'click() is in palette.lua')
  local looks, hits, waits, answers_on = 0, 0, {}, 3
  local env = { shown = true, ui = {}, CFG = cfg, press = 0, press_now = 0, click_at_mouse = function()
    looks = looks + 1
    if looks >= answers_on then hits = hits + 1; return true end
    return false
  end, ExecuteInGameThreadWithDelay = function(ms, fn) waits[#waits + 1] = ms; fn() end }
  local click = load(body .. '\nreturn click', 'click', 't', env)()
  click()
  check(looks == 3 and hits == 1 and #waits == 2, 'a click is carried out once, when the mouse answers')
  check(waits[1] == cfg.click_wait_ms, 'it waits between looks')
  looks, answers_on = 0, math.huge
  click()
  check(looks == cfg.click_tries, 'a click on nothing stops looking')
  looks, env.shown = 0, false
  click()
  check(looks == 0, 'nothing is looked for while the panel is closed')
end
for size in pairs(cfg.sizes) do
  check(cfg.game.fonts[cfg.faces[size]] ~= nil, 'the text size ' .. size .. " is set in one of the game's fonts")
end
for _, theme in ipairs(cfg.limits.theme) do
  local colours = route.colours({ colors = cfg.colors, themes = cfg.themes, theme = theme })
  for name, shape in pairs(cfg.shapes) do
    check(shape.radius > 0 and (shape.outline == nil or colours[shape.outline] ~= nil),
      'the shape ' .. name .. ' has a radius, and an edge colour the theme ' .. theme .. ' has')
  end
end
check(type(cfg.key) == 'string' and type(cfg.word) == 'string' and cfg.tries >= 1, 'the settings name a key and a word')
check(cfg.nav.UP_ARROW == -1 and cfg.nav.DOWN_ARROW == 1 and cfg.run_key == 'RETURN',
  'the arrow keys move the choice one row and Enter runs it (UE4SS key names)')
local at = cfg.layout
check(at.left >= 0 and at.left < at.right and at.right <= 1 and at.top >= 0 and at.top < 1,
  'the palette is inside the screen')
check(cfg.max_rows >= 1 and cfg.list_height > 0 and cfg.read_ms > 0 and cfg.answer_lines >= 1,
  'it keeps rows in a list of its own height and reads the search line while it shows')
local hint = {}
for _, h in ipairs(cfg.hints) do
  hint[h.label] = route.hint(h.key, cfg, { tabs = 5 })
  check(hint[h.label] ~= '' and not hint[h.label]:find('[{}]') and not hint[h.label]:find('nil', 1, true),
    'the hint ' .. h.label .. ' names its key: ' .. hint[h.label])
end
check(hint.Send == 'Enter, double click' and hint.Close == 'Esc' and hint.Keys == 'F1',
  'a hint names its key as people say it')
check(hint['Next line'] == 'Tab' and hint['Change it'] == 'Left Right' and hint['Edit first'] == 'Ctrl+E',
  'Tab walks the lines, the arrows change one, and editing has a chord of its own')
do
  local waits = {}
  for _, name in ipairs(cfg.fixed) do waits[name] = true end
  for name in pairs(cfg) do
    if name == 'key' or name == 'nav' or name:find('_keys?$') or name:find('_modifier$') then
      check(waits[name], 'the key setting ' .. name .. ' is one that waits for a restart, as its key bind does')
    end
  end
  check(waits.caps, 'capitals are set when the panel is built, so that setting waits too')
end
check(not (cfg.edit_modifier == 'SHIFT' and cfg.edit_key == 'TAB'),
  "no shipped chord is Shift+Tab, which opens Steam's overlay")
check(hint.Action == 'Ctrl+Left Right' and hint.For == 'Ctrl+Up Down' and hint.Page == 'PgUp PgDn',
  'keys that step are named from the step back to the step on')
check(hint.Tabs == 'Alt 1-5', 'the tabs hint counts the tabs on screen')
check(route.hint('{run_key}', { run_key = 'F5' }) == 'F5', "a key a player set is the one the hint names")
check(route.hint('{run_key}', { run_key = 'RETURN', key_words = { RETURN = 'Entrée' } }) == 'Entrée',
  "a key is written in the settings' own words")

local sent = route.typed('RunMacro Superman', { runmacro = true }, 'mp', 'RunMacro')
check(sent.line == 'RunMacro Superman' and sent.here == true, 'a typed macro runs on this PC')
sent = route.typed('HealMe', { healme = true }, 'mp', 'RunMacro')
check(sent.line == 'HealMe' and not sent.here, 'a typed game command goes as it is')
check(route.typed('who', {}, 'mp', 'RunMacro').line == 'mp who', "another typed line goes to the server's console")
check(route.typed('  ', {}, 'mp', 'RunMacro') == nil, 'nothing typed goes nowhere')
local kinds = {}
for _, t in ipairs(cfg.tabs) do
  check(type(t.label) == 'string' and t.label ~= '', 'a tab has a label')
  kinds[t.kind or 'all'] = true
end
check(kinds.all and kinds.item and kinds.server and kinds.command and kinds.recent,
  'one tab for each kind of row, and one for all')
for _, a in ipairs(cfg.item_actions) do
  check(a.line:find('{id}', 1, true), 'the item action ' .. a.label .. ' names the item')
end
check(cfg.items.show_unpublished == false, 'unpublished items are hidden as shipped')
local knife = 'UWEItemType /Game/Data/ItemType/Tools/DA_Knife_ItemType.DA_Knife_ItemType'
check(knife:match(cfg.items.category) == 'Tools', 'the category is the folder the item lives in')
for key, message in pairs(cfg.text) do
  check(type(message) == 'string' and message ~= '', 'the text ' .. key .. ' has words')
end
for key, c in pairs(cfg.colors) do
  check(c.R and c.G and c.B and c.A and c.A <= 1, 'the colour ' .. key .. ' is R, G, B and A')
end

-- A number before or after the search is how many: the search is the rest.
local search, count = route.count('glass 10')
check(search == 'glass' and count == 10, 'glass 10 searches glass and counts 10')
search, count = route.count('titanium ingot')
check(search == 'titanium ingot' and count == nil, 'no number, no count')
search, count = route.count('glass 0')
check(search == 'glass 0' and count == nil, 'a count of 0 is no count')
search, count = route.count('10 glass')
check(search == 'glass' and count == 10, 'a number first counts too')
search, count = route.count('glass x10')
check(search == 'glass' and count == 10, 'x10 counts 10')
search, count = route.count('10x enameled glass')
check(search == 'enameled glass' and count == 10, '10x first counts 10')
search, count = route.count('10')
check(search == '10' and count == nil, 'a number alone is a search, not a count')

-- History: the lines run from the palette, newest first.
local recent = route.remember({}, 'help')
recent = route.remember(recent, 'Item DA_Glass_ItemType 10')
recent = route.remember(recent, ' help ')
check(recent[1] == 'help' and recent[2] == 'Item DA_Glass_ItemType 10' and #recent == 2,
  'a line run again moves to the front, once')
check(#route.remember({ 'a', 'b', 'c' }, 'd', 3) == 3, 'at most max lines are kept')
check(route.remember({ 'a' }, '  ')[1] == 'a', 'an empty line is not kept')

local function unfinished(name)
  for _, pattern in ipairs(cfg.items.unfinished) do if name:find(pattern) then return true end end
  return false
end
local marked = { '[PLACEHOLDER FIX OR DELETE]', '[PH] Resource Overflow', '[DEPRECATED] Old Tank', '[TEST] Box' }
for _, name in ipairs(marked) do
  check(unfinished(name), 'an item the game marks unfinished is hidden: ' .. name)
end
check(not unfinished('#LeviathanAwakens Poster') and not unfinished('Acid rain'), 'a finished item stays')

local base = { key = 'F2', layout = { top = 0.2, left = 0.36 }, tabs = { 'A', 'B' } }
route.merge(base, { key = 'F3', layout = { top = 0.1 }, tabs = { 'C' } })
check(base.key == 'F3' and base.layout.top == 0.1 and base.layout.left == 0.36,
  "a player's own settings change only the keys they name")
check(#base.tabs == 1 and base.tabs[1] == 'C', 'a list in them replaces the shipped list whole')
check(route.merge(base, 'not a table') == base, 'settings that are not a table change nothing')
route.merge(base, { tabs = {} })
check(#base.tabs == 0, 'an empty list empties a shipped list')
local refused = {}
route.merge(base, { key = 5, kee = 'F4', layout = { top = 'high', bottom = 0.9 } }, refused)
check(base.key == 'F3' and base.kee == nil and base.layout.top == 0.1,
  'a value of the wrong type and a name that is not a setting are left out')
check(base.layout.bottom == 0.9, 'a new name inside a table of settings is taken')
table.sort(refused)
check(#refused == 3 and refused[1] == 'kee is not a setting'
  and refused[2] == 'key is a number; the setting is a string'
  and refused[3] == 'layout.top is a string; the setting is a number',
  'each one left out is named: ' .. table.concat(refused, ' | '))

-- A player's own file, as route.load_values reads it.
local function own_file(body)
  local path = os.tmpname()
  local f = assert(io.open(path, 'w'))
  f:write(body)
  f:close()
  local t, err = route.load_values(path, 10000)
  os.remove(path)
  return t, err, path:match('([^/\\]+)$')
end
local t, err = own_file("return { key = os and 'escaped' or 'kept', made = string and 1 or 0 }")
check(t.key == 'kept' and t.made == 0 and err == nil, 'an own file runs with no libraries')
t, err = route.load_values(os.tmpname() .. '-absent', 10000)
check(t == nil and err == nil, 'no file is no error')
local fname
t, err, fname = own_file("return { key = 'F3'\n  layout = 1 }")
check(t == nil and err:sub(1, #fname + 3) == fname .. ':2:',
  'a file that does not compile says its name and line: ' .. tostring(err))
t, err, fname = own_file("local x = nil\nreturn { x.y }")
check(t == nil and err:sub(1, #fname + 3) == fname .. ':2:', 'a file that throws says its name and line')
t, err, fname = own_file('while true do end')
check(t == nil and err == fname .. ': stopped after 10000 steps without finishing',
  'a file that never finishes is stopped')
check(debug.gethook() == nil, 'and nothing is left counting steps')
t, err, fname = own_file("return 'F3'")
check(t == nil and err == fname .. ': returns no table', 'a file that returns something else is not used')
check(cfg.own_steps >= 100000, 'the shipped limit leaves room for a long list of rows')
for _, name in ipairs({ cfg.own_settings, cfg.own_commands, cfg.own_prefs, cfg.history.file, cfg.pins.file,
  cfg.write_test }) do
  check(name:match('^\\[%w%-%.]+$') ~= nil, name .. ' is a file name, kept in one folder with the others')
end

-- The game draws these files' text as UTF-8: a byte that isn't (a Latin-1 middle dot) shows as a broken glyph.
for _, name in ipairs({ 'config.lua', 'catalog.lua', 'palette.lua', 'route.lua', 'main.lua' }) do
  local f = assert(io.open(DIR .. name, 'rb'))
  local body = f:read('a')
  f:close()
  check(utf8.len(body) ~= nil, name .. ' is valid UTF-8')
end

-- main.lua as UE4SS loads it: with what it needs it binds its keys; without one of them it binds
-- none and says which.
do
  -- home: whether the launcher's folder can be written to. The files a player may have are not there.
  local function load_mod(without, version, home)
    local bound, said = 0, {}
    local files = setmetatable({ open = function(path, ...)
      if path:find(cfg.write_test, 1, true) then
        return home and path:find('C:\\Local' .. cfg.home, 1, true) and { close = function() end } or nil
      end
      if path:find('console-', 1, true) then return nil end
      if not path:find('version.txt', 1, true) then return io.open(path, ...) end
      return version and { read = function() return version end, close = function() end }
    end }, { __index = io })
    local system = setmetatable({ getenv = function() return 'C:\\Local' end, remove = function() end },
      { __index = os })
    local env = setmetatable({ io = files, os = system, print = function(s) said[#said + 1] = s end,
      RegisterKeyBind = function() bound = bound + 1 end, RegisterHook = function() end,
      Key = setmetatable({}, { __index = function(_, k) return k end }),
      ModifierKey = setmetatable({}, { __index = function(_, k) return k end }) }, { __index = _G })
    env._G = env
    for _, name in ipairs(cfg.ue4ss.needs) do env[name] = env[name] or function() end end
    if without then env[without] = nil end
    env.dofile = function(path) return assert(loadfile(path, 't', env))() end
    env.dofile(DIR .. 'main.lua')
    return bound, table.concat(said)
  end
  local bound, said = load_mod()
  check(bound > 10 and said:find('F2 shows and closes', 1, true),
    'with a UE4SS that has what it needs, the keys are bound')
  check(not said:find('version', 1, true), 'a copy with no version file names no version')
  check(said:find('your own files are read from ' .. DIR .. '..\n', 1, true),
    "without the launcher's folder a player's files are kept in the mod's own")
  check(select(2, load_mod(nil, nil, true)):find('your own files are read from C:\\Local\\Moonpool\n', 1, true),
    "with the launcher's folder they are kept there")
  check(select(2, load_mod(nil, '1.2.3')):find('] version 1.2.3\n', 1, true), "a released copy's version is in the log")
  check(not select(2, load_mod(nil, '<b>1</b>')):find('version', 1, true), 'a version that is not one is not logged')
  for _, name in ipairs(cfg.ue4ss.needs) do
    bound, said = load_mod(name)
    check(bound == 0 and said:find('this UE4SS has no ' .. name .. ',', 1, true)
      and said:find(cfg.ue4ss.since, 1, true),
      'without ' .. name .. ' no key is bound and the log says so')
  end
end

do
  local rest, name = route.who('gold 5 @jo', 'mp')
  check(rest == 'gold 5' and name == 'jo', 'a word led by @ names who it is for and leaves the search')
  rest, name = route.who('@Jo gold', 'mp')
  check(rest == 'gold' and name == 'Jo', 'wherever it is in the search')
  rest, name = route.who('gold', 'mp')
  check(rest == 'gold' and name == nil, 'a search with no @ names no one')
  rest, name = route.who('MP @john heal', 'mp')
  check(rest == 'MP @john heal' and name == nil, "a line for the server's console keeps its @")
  rest, name = route.who('a@b.c gold', 'mp')
  check(rest == 'a@b.c gold' and name == nil, 'an @ inside a word is not a name')
  rest, name = route.who('gold @', 'mp')
  check(rest == 'gold' and name == '', 'an @ alone names no one yet')
end

do
  local limits = { scale = { 0.75, 2 }, theme = { 'default', 'contrast', 'light' },
    ['layout.left'] = { 0, 0.45 }, ['layout.right'] = { 0.55, 1 } }
  local function fresh() return { scale = 1, theme = 'default', layout = { left = 0.33, right = 0.67, top = 0.16 } } end
  local said_no = {}
  local got = route.merge(fresh(), { scale = 5, theme = 'pink', layout = { left = 0.4, right = 0.2 } }, said_no, limits)
  check(got.scale == 1 and got.theme == 'default' and got.layout.left == 0.4 and got.layout.right == 0.67,
    'a setting outside its limits is left as shipped; the ones inside are taken')
  local why = table.concat(said_no, '|')
  check(#said_no == 3 and why:find('scale is 5; it goes from 0.75 to 2', 1, true)
    and why:find('theme is pink; it is one of default, contrast, light', 1, true)
    and why:find('layout.right is 0.2', 1, true), 'and each is named with what it may be')
  check(route.get(got, 'layout.left') == 0.4 and route.get(got, 'layout.none.deeper') == nil
    and route.get(got, 'scale.x') == nil, 'a setting is read by its path')
  local prefs = {}
  route.set(prefs, 'layout.left', 0.3)
  local theirs = { history = { file = 'x', keep = 9 }, own_steps = 5 }
  check(route.unset(theirs, 'history.file') and route.unset(theirs, 'own_steps') and theirs.history.keep == 9
    and theirs.history.file == nil and not route.unset(theirs, 'pins.file') and not route.unset(nil, 'scale'),
    'a setting is taken out by its path, and only when it is there')
  check(#route.pins('a\nb\nc\n', 2) == 2, 'no more pins are read than are kept')
  route.set(prefs, 'scale', 1.25)
  check(prefs.layout.left == 0.3 and prefs.scale == 1.25, 'and written by it, the tables on the way made')

  local c = route.changes(fresh(), { { 'scale', 0.25 } }, limits)
  check(#c == 1 and c[1][1] == 'scale' and c[1][2] == 1.25, 'a row moves a number by its step')
  check(route.changes({ scale = 2 }, { { 'scale', 0.25 } }, limits) == nil, 'and does nothing at the limit')
  check(route.changes({ scale = 0.1 + 0.2 }, { { 'scale', 0.7 } }, limits)[1][2] == 1, 'the sum is rounded')
  c = route.changes(fresh(), { { 'theme' } }, limits)
  check(c[1][2] == 'contrast', 'a row with no step takes the next word')
  check(route.changes({ theme = 'light' }, { { 'theme' } }, limits)[1][2] == 'default', 'the first after the last')
  check(route.changes({ theme = 'gone' }, { { 'theme' } }, limits)[1][2] == 'default',
    'and the first for a word it lacks')
  c = route.changes(fresh(), { { 'layout.left', -0.02 }, { 'layout.right', -0.02 } }, limits)
  check(#c == 2 and c[1][2] == 0.31 and c[2][2] == 0.65, 'two settings move together')
  check(route.changes({ layout = { left = 0.01, right = 0.6 } },
    { { 'layout.left', -0.02 }, { 'layout.right', -0.02 } }, limits) == nil,
    'when one of them would leave its limits neither moves')

  local file = route.prefs_text({ scale = 1.25, theme = 'light', layout = { left = 0.31, right = 0.65 },
    skipped = true, [1] = 'no' }, 'written by the palette')
  check(file == '-- written by the palette\nreturn {\n  layout = {\n    left = 0.31,\n    right = 0.65,\n  },\n'
    .. '  scale = 1.25,\n  theme = "light",\n}\n', 'the prefs file is plain Lua, keys in order')
  local back = load(file, '=prefs', 't', {})()
  check(back.scale == 1.25 and back.theme == 'light' and back.layout.right == 0.65, 'and reads back as it was written')
  check(route.prefs_text(nil, 'x') == '-- x\nreturn {\n}\n', 'no prefs: an empty table')
end

-- The themes: every colour a theme names is one of the shipped colours, and its text can be read.
-- Colours here are linear, as the game takes them, so a colour's luminance is the weighted sum itself.
do
  local function luminance(c) return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B end
  local function contrast(a, b)
    local x, y = luminance(a) + 0.05, luminance(b) + 0.05
    return math.max(x, y) / math.min(x, y)
  end
  -- { text, what it is drawn on }: the row's name and its detail on the panel and on the chosen row,
  -- the search line, a tab, an action, a key's cap, a failure.
  local pairs_drawn = { { 'text', 'surface' }, { 'text', 'chosen' }, { 'text', 'field' }, { 'muted', 'surface' },
    { 'dim', 'surface' }, { 'accent', 'surface' }, { 'amber', 'surface' }, { 'accent', 'key' },
    { 'failed', 'surface' } }
  for _, theme in ipairs(cfg.limits.theme) do
    local c = route.colours({ colors = cfg.colors, themes = cfg.themes, theme = theme, opacity = 1 })
    for name in pairs(cfg.themes[theme] or {}) do
      check(cfg.colors[name] ~= nil, 'the theme ' .. theme .. ' names a colour the palette has: ' .. name)
    end
    check(theme == 'default' or cfg.themes[theme] ~= nil, 'the theme ' .. theme .. ' has colours')
    local least = theme == 'contrast' and 7 or 4.5
    for _, pair in ipairs(pairs_drawn) do
      local ratio = contrast(c[pair[1]], c[pair[2]])
      check(ratio >= least, string.format('%s: %s on %s has contrast %.1f, at least %s', theme, pair[1], pair[2],
        ratio, least))
    end
  end
  local see_through = route.colours({ colors = cfg.colors, themes = cfg.themes, theme = 'default', opacity = 0.5 })
  check(see_through.surface.A == 0.5 and cfg.colors.surface.A == 1 and see_through.field.A == 1,
    "opacity thins the panel's background only, and leaves the shipped colour as it was")
  for kind, mark in pairs(cfg.marks) do
    check(route.fill(mark, { label = 'X' }) ~= 'X' and route.fill(mark, { label = 'X' }):find('X', 1, true),
      'what is chosen is marked in its text: ' .. kind)
  end
end

-- The Settings rows: each moves settings that exist and have limits, or does something the palette knows.
do
  local acts = { read_again = true, clear_recent = true, clear_pins = true, shipped = true }
  for _, row in ipairs(cfg.settings) do
    check((row.change ~= nil) ~= (row.act ~= nil), 'the row ' .. row.name .. ' changes a setting or does one thing')
    check(row.act == nil or acts[row.act], 'the row ' .. row.name .. ' does something the palette knows')
    for _, c in ipairs(row.change or {}) do
      check(route.get(cfg, c[1]) ~= nil and cfg.limits[c[1]] ~= nil,
        'the row ' .. row.name .. ' moves a setting with limits: ' .. c[1])
    end
    check(row.change == nil or route.changes(cfg, row.change, cfg.limits) ~= nil
      or route.get(cfg, row.change[1][1]) == cfg.limits[row.change[1][1]][2],
      'the row ' .. row.name .. ' can move from the shipped settings, unless they are at its limit')
  end
  for _, name in ipairs(cfg.fixed) do
    check(cfg[name] ~= nil, 'a setting that waits for a restart is a setting: ' .. name)
  end
  for path, limit in pairs(cfg.limits) do
    local v = route.get(cfg, path)
    check(route.merge({ x = v }, { x = v }, {}, { x = limit }).x == v and #limit >= 2,
      'the shipped ' .. path .. ' is inside its own limits')
  end
  check(route.same({ a = { 1, 2 }, b = 'x' }, { a = { 1, 2 }, b = 'x' })
    and not route.same({ a = { 1 } }, { a = { 1, 2 } }) and not route.same({ a = 1 }, { a = 1, b = 2 })
    and not route.same('F2', 'F3'), 'two settings are compared table by table')
end

do
  local pins, on = route.pin({}, 'item:DA_Gold_ItemType', 3)
  check(on == true and pins[1] == 'item:DA_Gold_ItemType', 'a row is pinned by its key')
  pins, on = route.pin(pins, 'line:slomo 1', 3)
  check(on == true and #pins == 2, 'a second pin goes after the first')
  local file = route.pins_text(pins)
  check(file == 'item:DA_Gold_ItemType\nline:slomo 1\n', 'the pins file: a key to a line, in order')
  local back = route.pins(file)
  check(#back == 2 and back[1] == pins[1] and back[2] == 'line:slomo 1', 'and reads back as it was written')
  check(#route.pins('a\r\n\n  \na\nb') == 2, 'an empty line and a key held twice are skipped')
  pins, on = route.pin(pins, 'line:slomo 1', 3)
  check(on == false and #pins == 1, 'pinning a pinned row takes the pin away')
  local full, went = route.pin({ 'a', 'b', 'c' }, 'd', 3)
  check(went == nil and #full == 3, 'a full list takes no more pins')
  check(select(2, route.pin(full, 'b', 3)) == false, 'and still lets one go')
  check(route.pins_text({}) == '' and #route.pins('') == 0, 'no pins: an empty file')
  check(select(2, route.pin({}, 'line:a\nb', 3)) == false, 'a key with a line break in it is not pinned')
end

if failures > 0 then os.exit(1) end
print('console client: ok')
