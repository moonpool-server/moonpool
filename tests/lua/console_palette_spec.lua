-- Tests for client-mods/MoonpoolConsole/Scripts/palette.lua, run against a stand-in for the game:
-- objects that answer the calls the palette makes, and timers that run when the spec says so.
--   lua5.4 tests/lua/console_palette_spec.lua   (from the repository root)
-- It shows that the palette's own steps hold together (open, search, send, pin, settings, close).
-- It does not show what the game does with a call; that is seen in the game.
local DIR = 'client-mods/MoonpoolConsole/Scripts/'
local cfg = dofile(DIR .. 'config.lua')
local G = cfg.game

local failures = 0
local function check(cond, what)
  if cond then print('ok ' .. what) else failures = failures + 1; print('not ok ' .. what) end
end

-- ---- the stand-in ------------------------------------------------------------------------------

local made, sent, console, said, timers, loop = {}, {}, {}, {}, {}, nil
local while_reading
local Object = {}
local function object(fields)
  local o = setmetatable(fields or {}, Object)
  made[#made + 1] = o
  return o
end
local methods = {}
Object.__index = function(self, key)
  if methods[key] then return methods[key] end
  local child = object({ fname = tostring(key) })  -- a property nobody set: an object that says nothing
  rawset(self, key, child)
  return child
end
function methods.IsValid(self) return rawget(self, 'gone') ~= true end
function methods.GetFullName(self) return rawget(self, 'full') or rawget(self, 'fname') or '' end
function methods.GetFName(self) return { ToString = function() return rawget(self, 'fname') or '' end } end
function methods.GetOuter(self) return rawget(self, 'outer') or object({ fname = 'Nothing' }) end
function methods.GetClass(self) return object({ fname = rawget(self, 'class') or 'Object' }) end
function methods.IsA() return true end
function methods.GetAddress(self) return self end
function methods.ToString(self) return rawget(self, 'text') or '' end
function methods.GetArrayNum() return 0 end
function methods.ForEachProperty(self, each) for _, p in ipairs(rawget(self, 'props') or {}) do each(p) end end
function methods.Create()
  local input = object({ fname = G.font_from, [G.label_font] = { FontObject = 1, TypefaceFontName = 'Regular' } })
  return object({ class = G.panel_class, [G.tree] = object({ [G.root] = object({ children = { input } }) }) })
end
function methods.AddToViewport() end
function methods.SetInputMode_GameAndUIEx() end
function methods.SetInputMode_GameOnly() end
function methods.ExecuteConsoleCommand(_, _, line) console[#console + 1] = line end
function methods.ServerCheat(_, line) sent[#sent + 1] = line end
function methods.CallFunction(self, fn, a)
  local path = rawget(fn, 'path')
  if path == G.set_text and a == cfg.text.reading then
    -- The palette says it is reading: whether its player and amount lines are laid out while the
    -- game's lists open.
    while_reading = {}
    for _, o in ipairs(made) do
      local label = rawget(o, 'text')
      if label == cfg.text.for_label or label == cfg.text.amount_label then
        while_reading[label] = rawget(rawget(o, 'inside'), 'visibility')
      end
    end
  end
  if path == G.set_text or path == G.textbox_set then rawset(self, 'text', a)
  elseif path == G.textbox_get then return { ToString = function() return rawget(self, 'text') or '' end }
  elseif path == G.set_font or path == G.textbox_font then rawset(self, 'font', a)
  elseif path == G.set_text_color then rawset(self, 'color', a.SpecifiedColor)
  elseif path == G.set_brush_color then rawset(self, 'brush', a)
  elseif path == G.set_brush then rawset(self, 'shape', a)
  elseif path == G.set_transform then rawset(self, 'transform', a)
  elseif path == G.set_content_color then rawset(self, 'tint', a)
  elseif path == G.set_wrap then rawset(self, 'wraps', a)
  elseif path == G.has_authority then return rawget(self, 'runs_world') == true
  elseif path == G.set_visibility then rawset(self, 'visibility', a)
  elseif path == G.set_anchors then rawset(self, 'anchors', a)
  elseif path == G.set_max_height then rawset(self, 'max_height', a)
  elseif path == G.child_count then return #(rawget(self, 'children') or {})
  elseif path == G.child_at then return rawget(self, 'children')[a + 1]
  elseif path == G.set_content then rawset(a, 'inside', self)
  elseif path == G.add_child then rawset(a, 'inside', self); return object({ fname = 'Slot' })
  elseif path == G.add_to_canvas then return object({ fname = 'Slot' })
  elseif path == G.is_hovered then return rawget(self, 'mouse') == true
  elseif path == G.has_focus or path == G.is_published then return true
  elseif path == G.is_hovered or path == G.is_equippable or path == G.is_activated then return false
  end
  return nil
end

local tags_on = {}
local player = object({ fname = 'Player', Pawn = object({ fname = 'Body' }), runs_world = true,
  [G.cheat_manager] = object({ fname = 'Cheats',
    [G.has_tag] = function(_, tag) return tags_on[tag.TagName] == true end }) })
local function item(id, label, folder)
  return object({ fname = id, full = '/Game/Data/ItemType/' .. folder .. '/' .. id,
    [G.item_label] = object({ text = label }),
    [G.item_category] = object({ [G.tag_name] = object({ text = 'None' }) }) })
end
local items = { item('DA_Axe', 'Axe', 'Tools'), item('DA_Gold', 'Gold', 'Resource'),
  item('DA_Coal', 'Coal', 'Resource') }
local cheats = object({ fname = 'SN2' .. G.cheat_owner })
local functions = { object({ fname = 'Slomo', outer = cheats,
  props = { object({ fname = 'Rate', class = 'FloatProperty' }) } }), object({ fname = 'God', outer = cheats }),
  object({ fname = 'ToggleGlobalTag', outer = cheats,
    props = { object({ fname = 'TagName', class = 'StrProperty' }) } }) }
local paths = {}

-- A folder of its own for the files the palette keeps, so a run leaves nothing behind in the mod's.
local home = os.tmpname()
os.remove(home)
local kept = { cfg.own_prefs, cfg.own_settings, cfg.own_commands, cfg.pins.file, cfg.history.file }
local function file(name) return home .. cfg.home .. name end
local function read(name)
  local f = io.open(file(name), 'r')
  local text = f and f:read('a')
  if f then f:close() end
  return text
end
local function write(name, text) local f = assert(io.open(file(name), 'w')); f:write(text); f:close() end

local game_state = object({ gone = true })  -- the game's player list; nobody else until the spec says so
-- A Moonpool server's command list, as the server writes it beside the mod: read from a file of the spec's.
local host_file = os.tmpname()
do
  local f = assert(io.open(host_file, 'w'))
  f:write('return { protocol = ' .. cfg.host_protocol .. ', word = "' .. cfg.word
    .. '", commands = { heal = { aliases = { "heal" }, per_player = true } } }')
  f:close()
end
local env = setmetatable({
  io = setmetatable({ open = function(path, mode)
    if path:sub(-#cfg.host_commands) == cfg.host_commands then path = host_file end
    return io.open(path, mode)
  end }, { __index = io }),
  print = function(s) said[#said + 1] = s end,
  os = setmetatable({ getenv = function() return home end }, { __index = os }),
  FText = function(s) return s end,
  FName = function(s) return s end,
  StaticFindObject = function(path)
    paths[path] = paths[path] or object({ path = path, fname = path })
    return paths[path]
  end,
  StaticConstructObject = function(class) return object({ class = rawget(class, 'path') }) end,
  FindAllOf = function(class)
    return ({ [G.controller] = { player }, [G.item_class] = items })[class] or {}
  end,
  FindFirstOf = function() return game_state end,
  FindObjects = function() return functions end,
  ExecuteInGameThreadWithDelay = function(_, fn) timers[#timers + 1] = fn end,
  LoopInGameThreadWithDelay = function(_, fn) loop = fn; return 1 end,
  CancelDelayedAction = function() loop = nil end,
}, { __index = _G })
env._G = env
env.dofile = function(path) return assert(loadfile(path, 't', env))() end
-- Everything waiting on a timer runs, and what that queues; then the search line is read once.
local function settle()
  local n = 0
  while #timers > 0 and n < 2000 do n = n + 1; table.remove(timers, 1)() end
  if loop then loop() end
end
local function log() return table.concat(said) end
local function widgets(class)
  local out = {}
  for _, o in ipairs(made) do if rawget(o, 'class') == class then out[#out + 1] = o end end
  return out
end
local function on_screen(text)
  for _, o in ipairs(widgets(G.text_block)) do if rawget(o, 'text') == text then return o end end
  return nil
end

-- ---- the palette, used as a player uses it -----------------------------------------------------

local palette = env.dofile(DIR .. 'palette.lua')
local function box() return widgets(G.textbox_class)[1] end
local function type_in(text) rawset(box(), 'text', text); settle() end
local function enter() palette.run(); settle() end

palette.toggle()
settle()
check(log():find('3 items, 3 game commands', 1, true) ~= nil, 'the first opening reads the items and the commands')
check(not log():find('could not be shown', 1, true) and not log():find(' failed ', 1, true),
  'and nothing fails on the way: ' .. log():gsub('%s+', ' '):sub(-200))
check(on_screen('[All]') ~= nil and on_screen('Items') ~= nil, 'the tab in use is marked in its text')
check(on_screen('Server') and rawget(on_screen('Server'), 'text') == 'Server', 'the tabs are drawn')

type_in('axe')
check(on_screen('> Axe') ~= nil, 'a search finds the item, and the chosen row is marked in its text')
check(on_screen('Enter sends: Item DA_Axe 1') ~= nil, 'the preview says what Enter sends')
enter()
check(sent[#sent] == 'Item DA_Axe 1' and on_screen('Sent: Item DA_Axe 1') ~= nil, 'Enter sends it, and says so')
check(read(cfg.history.file) == 'Item DA_Axe 1\n', 'the line is kept in the history')

type_in('gpld')
check(on_screen('> Gold') ~= nil and on_screen('no exact match; closest: 1') ~= nil,
  'a search one letter off shows the closest row and says it is not exact')

check(on_screen('[All]') and rawget(widgets(G.wrap_box)[1], 'children') == nil and #widgets(G.wrap_box) == 4,
  'the tabs sit in a box that wraps, as the key hints do')
-- The game's look: its fonts by the size of a text, rounded boxes, capitals on tabs and actions.
do
  local outlined, round = 0, 0
  for _, o in ipairs(widgets(G.border)) do
    local shape = rawget(o, 'shape')
    if shape and shape.DrawAs == G.rounded_box then
      round = round + 1
      if shape.OutlineSettings.Width == cfg.shapes.frame.width then outlined = outlined + 1 end
    end
  end
  check(round > cfg.max_rows and outlined == 1,
    'the panel, its rows and its chips are rounded boxes; the panel has an edge')
  local tab_text, title = on_screen('[All]'), on_screen(cfg.text.title)
  check(rawget(tab_text, 'transform') == G.to_upper and rawget(title, 'transform') == nil,
    'a tab is drawn in capitals; a text with words of its own is not')
  check(rawget(rawget(tab_text, 'font').FontObject, 'path') == G.fonts.heading
    and rawget(rawget(box(), 'font').FontObject, 'path') == G.fonts.body,
    "headings are in the game's heading font and the search line in its text font")
end

do
  local then_ = while_reading or {}
  check(then_[cfg.text.for_label] == G.collapsed and then_[cfg.text.amount_label] == G.collapsed,
    'the player and amount lines are not laid out while the first opening reads the game')
end

type_in('slomo ')
check(on_screen('Slomo  [ <Rate: number> ]') ~= nil, "a command's parameter is marked while its line is typed")

-- A line that sets a tag says whether the game has it on, where this PC runs the world.
local function preview_starting(with)
  for _, o in ipairs(widgets(G.text_block)) do
    local text = rawget(o, 'text')
    if type(text) == 'string' and text:sub(1, #with) == with then return text, o end
  end
  return nil
end
type_in('ToggleGlobalTag Cheat.Test')
local line, shown_in = preview_starting('Enter sends: ToggleGlobalTag Cheat.Test')
check(line == 'Enter sends: ToggleGlobalTag Cheat.Test' .. cfg.text.tag_off and rawget(shown_in, 'wraps') == true,
  'a line that sets a tag says the tag is not on, on a line that wraps')
tags_on['Cheat.Test'] = true
type_in('ToggleGlobalTag Cheat.Test ')
type_in('ToggleGlobalTag Cheat.Test')
check(preview_starting('Enter sends: ToggleGlobalTag') == 'Enter sends: ToggleGlobalTag Cheat.Test' .. cfg.text.tag_on,
  'and says it is on once the game says so')
rawset(player, 'runs_world', false)
type_in('ToggleGlobalTag Cheat.Test ')
type_in('ToggleGlobalTag Cheat.Test')
check(preview_starting('Enter sends: ToggleGlobalTag') == 'Enter sends: ToggleGlobalTag Cheat.Test',
  "on someone else's server it says nothing about the tag")
rawset(player, 'runs_world', true)

-- Pin: the last action of a row; nothing is sent.
type_in('axe')
palette.step_action(-1)
check(on_screen('[Pin]') ~= nil and on_screen(cfg.text.pin_preview) ~= nil, 'the last action of a row is Pin')
local before = #sent
enter()
check(#sent == before and on_screen('Pinned: Axe') ~= nil and read(cfg.pins.file) == 'item:DA_Axe\n',
  'Enter on Pin pins the row, keeps it, and sends nothing')
type_in('')
check(on_screen('> * Axe') ~= nil and on_screen('Pinned') ~= nil, 'the pinned row is first, marked')
palette.step_action(-1)
check(on_screen('[Unpin]') ~= nil, 'a pinned row offers Unpin')
enter()
check(read(cfg.pins.file) == '' and on_screen('Unpinned: Axe') ~= nil, 'and Unpin takes the pin away')

-- Settings rows: applied to what is on screen, kept, and never sent.
local function size_of(text) return rawget(on_screen(text), 'font').Size end
type_in('text larger')
local row_size = size_of('> Text larger')
enter()
check(size_of('> Text larger') == math.floor(cfg.sizes.row * 1.25 + 0.5) and size_of('> Text larger') > row_size,
  'Text larger makes the text on screen larger at once')
check(read(cfg.own_prefs):find('scale = 1.25', 1, true) ~= nil and #sent == before,
  'and keeps it in the prefs file, with nothing sent')
check(on_screen('Text larger: now 1.25') ~= nil, 'the receipt says what it is now')
type_in('next theme')
enter()
local black = 0
for _, o in ipairs(widgets(G.border)) do
  local b = rawget(o, 'brush')
  if b and b.R == 0 and b.G == 0 and b.B == 0 and b.A == 1 then black = black + 1 end
end
local edges = 0
for _, o in ipairs(widgets(G.border)) do
  local shape = rawget(o, 'shape')
  local edge = shape and shape.OutlineSettings.Width > 0 and shape.OutlineSettings.Color.SpecifiedColor
  if edge and edge.G == cfg.themes.contrast.edge.G and edge.R == cfg.themes.contrast.edge.R then edges = edges + 1 end
end
check(edges == 2, "the edges of the panel and the search line take the theme's colour")
check(black == 1 and rawget(on_screen('> Next theme'), 'color').G == cfg.themes.contrast.text.G
  and cfg.colors.text.G ~= cfg.themes.contrast.text.G, 'Next theme recolours the panel and its text')
local function typed_colour()
  for _, o in ipairs(widgets(G.border)) do if rawget(o, 'tint') then return rawget(o, 'tint') end end
end
enter()
check(typed_colour().R == cfg.themes.light.text.R and typed_colour().R ~= cfg.colors.text.R,
  'and the typed text takes the theme colour too (the light theme has dark text)')
enter()
enter()

write(cfg.own_settings, 'return { scale = 1.5 }')
write(cfg.own_commands, "return { { name = 'Daylight', line = 'DayOnly 1' } }")
type_in('read my files again')
enter()
check(size_of('> Read my files again') == math.floor(cfg.sizes.row * 1.5 + 0.5),
  "Read my files again lays the player's own settings on, over what the rows set")
type_in('daylight')
check(on_screen('> Daylight') ~= nil, "and reads the player's own rows")
type_in('text larger')
enter()
check(on_screen('Now: 1.5, set in console-settings.lua: change it there') ~= nil
  and read(cfg.own_prefs):find('scale = 1.25', 1, true) ~= nil,
  "a setting the player's file names is left to that file, and the row says so")
os.remove(file(cfg.own_settings))
type_in('shipped settings')
enter()
check(read(cfg.own_prefs) == nil and size_of('> Shipped settings') == cfg.sizes.row,
  'Shipped settings removes what the rows set and lays the shipped ones on')

write(cfg.own_settings, 'return { scale = 9, key = 5 }')
type_in('read my files again')
enter()
check(on_screen(cfg.text.problems) ~= nil and size_of('> Read my files again') == cfg.sizes.row,
  'a file with a value outside its limits is said on screen, and the value is not used')

type_in('resource')
check(on_screen('> Coal') ~= nil and on_screen('Gold') ~= nil and on_screen('2 results') ~= nil,
  "a category's name finds its items, and only them")

-- The Items tab with nothing typed: the categories first; Enter on one fills the search.
type_in('')
palette.pick_tab(2)
settle()
check(on_screen('[Items]') ~= nil and on_screen('> Resource') ~= nil and on_screen('category · items: 2') ~= nil
  and on_screen(cfg.text.fill_preview) ~= nil, 'the Items tab lists the categories first, most items first')
enter()
check(rawget(box(), 'text') == 'resource ' and #sent == before,
  'Enter on a category fills the search and sends nothing')
settle()
check(on_screen('> Coal') ~= nil and on_screen('2 results') ~= nil, "which shows the category's items")

-- The mouse. The game says which border the mouse is over; a click acts on that one.
local function area_of(text)
  local o = on_screen(text)
  while o and not (rawget(o, 'class') == G.border and rawget(o, 'visibility') == G.clickable) do
    o = rawget(o, 'inside')
  end
  return o
end
local function click_on(text)
  local area = assert(area_of(text), 'nothing to click for ' .. text)
  rawset(area, 'mouse', true)
  palette.click()
  settle()
  rawset(area, 'mouse', nil)
end
click_on('All')
check(on_screen('[All]') ~= nil and on_screen('Items') ~= nil and rawget(box(), 'text') == '',
  'a click on a tab shows it, with the search empty')
type_in('resource')
click_on('Gold')
before = #sent
check(on_screen('> Gold') ~= nil and on_screen('Coal') ~= nil and #sent == before,
  'a click on a row chooses it and sends nothing')
click_on('Spawn')
check(on_screen('[Spawn]') ~= nil and #sent == before, 'a click on an action picks it and sends nothing')
click_on('[Spawn]')
check(#sent == before + 1 and sent[#sent] == 'Spawn DA_Gold 1', 'a second click on it sends it')
click_on('> Gold')
click_on('> Gold')
check(#sent == before + 2 and sent[#sent]:find('DA_Gold', 1, true) ~= nil, 'two clicks on a row send it')
click_on('Pin')
click_on('[Pin]')
check(#sent == before + 2 and on_screen('* Gold') ~= nil, 'two clicks on Pin pin the row and send nothing')
type_in('')
click_on('Settings')
settle()
check(on_screen('[Settings]') ~= nil, 'the Settings tab opens by a click')
local prefs_before = read(cfg.own_prefs)
click_on('Panel wider')
click_on('> Panel wider')
check(read(cfg.own_prefs) ~= prefs_before and #sent == before + 2, 'two clicks on a Settings row change it')
click_on('Items')
settle()
click_on('> Resource')
click_on('> Resource')
check(rawget(box(), 'text') == 'resource ' and #sent == before + 2, 'two clicks on a category fill the search')
palette.click()
settle()
check(#sent == before + 2, 'a click on nothing does nothing')

-- How many, and who for, by clicks alone: nothing typed.
local function others(names)
  local list = { GetArrayNum = function() return #names end }
  for i, name in ipairs(names) do list[i] = object({ [G.player_name] = object({ text = name }) }) end
  rawset(game_state, 'gone', nil)
  rawset(game_state, G.player_array, list)
end
local many = {}
for i = 1, 9 do many[i] = 'Diver' .. i end
others(many)
palette.toggle()
settle()
palette.toggle()
settle()
click_on('> Resource')
click_on('> Resource')
settle()
check(on_screen(cfg.text.amount_label) ~= nil and on_screen('[1]') ~= nil and on_screen('25') ~= nil,
  'an item has an amount line, 1 marked')
click_on('25')
check(on_screen('[25]') ~= nil and preview_starting('Enter sends: Item DA_Coal 25') ~= nil and #sent == before + 2,
  'a click on an amount puts it in the line and sends nothing')
check(on_screen('[' .. cfg.text.me .. ']') ~= nil and on_screen('Diver9') ~= nil
  and on_screen(cfg.text.everyone) ~= nil, 'every one of nine other players has a place on the For line')
click_on('Diver9')
check(preview_starting('Enter sends: ' .. cfg.word .. ' @Diver9 Item DA_Coal 25') ~= nil,
  'a click on a player makes the line theirs')
click_on('[Give]')
click_on('[Give]')
check(sent[#sent] == cfg.word .. ' @Diver9 Item DA_Coal 25', 'and two clicks on the action send it')
click_on('Pin')
check(rawget(rawget(on_screen(cfg.text.amount_label), 'inside'), 'visibility') == G.collapsed,
  'Pin has no amount line')
type_in('coal 7')
check(on_screen('[25]') == nil and preview_starting('Enter sends: ' .. cfg.word .. ' @Diver9 Item DA_Coal 7') ~= nil,
  'a typed number wins over the amount clicked')
type_in('')
click_on('Server')
settle()
click_on('Diver2')
check(on_screen('> heal') ~= nil and preview_starting('Enter sends: ' .. cfg.word .. ' @Diver2 heal') ~= nil
  and rawget(rawget(on_screen(cfg.text.amount_label), 'inside'), 'visibility') == G.collapsed,
  "a server command for one player is picked the same way, with no amount line")

-- An amount belongs to the item it was picked for, and a click in between is not half of a double click.
click_on('Items')
settle()
click_on('> Resource')
click_on('> Resource')
settle()
click_on('10')
check(on_screen('[10]') ~= nil, 'the amount is marked for the item it was picked on')
click_on('* Gold')
check(on_screen('[1]') ~= nil and on_screen('[10]') == nil, 'and is not used for the next item')
before = #sent
click_on('[Give]')
click_on('5')
click_on('[Give]')
check(#sent == before and on_screen('[5]') ~= nil, 'a click on an amount between two on an action sends nothing')
-- A press that found nothing under the mouse keeps looking for a while; a newer press ends that.
type_in('resource ')
palette.click()
click_on('Spawn')
check(#sent == before and on_screen('[Spawn]') ~= nil,
  'an older press still looking is not a second click on what a newer one hit')
palette.click()
click_on('[Spawn]')
check(#sent == before, 'nor do two clicks with a press on nothing between them send')
click_on('[Spawn]')
check(#sent == before + 1, 'two presses in a row on it do')

-- A name the server could take for someone else is not sent.
others({ 'Jane', 'Jane Doe', 'Sam Reed' })
palette.toggle()
settle()
palette.toggle()
settle()
type_in('coal')
click_on('Jane Doe')
before = #sent
enter()
check(on_screen((cfg.text.unclear_named:gsub('{name}', 'Jane Doe'))) ~= nil and #sent == before,
  'a player whose first name is another player\'s whole name is not sent to')
click_on('Jane')
check(preview_starting('Enter sends: ' .. cfg.word .. ' @Jane Item DA_Coal 1') ~= nil, 'the other one is')
click_on('Sam Reed')
check(preview_starting('Enter sends: ' .. cfg.word .. ' @Sam Item DA_Coal 1') ~= nil,
  'and a name of two words nobody shares goes by its first')

-- Clear pins, and what a player's file may not set.
type_in('')
click_on('Settings')
settle()
type_in('clear pins')
enter()
check(read(cfg.pins.file) == '' and on_screen('* Gold') == nil, 'Clear pins empties the pins and their file')
write(cfg.own_settings, "return { history = { file = '\\\\..\\\\elsewhere.txt' }, own_steps = 5, scale = 1.25 }")
type_in('read my')
enter()
local function said_on_screen(part)
  for _, o in ipairs(widgets(G.text_block)) do
    if tostring(rawget(o, 'text') or ''):find(part, 1, true) then return true end
  end
  return false
end
check(said_on_screen('history.file cannot be set in this file') and said_on_screen('own_steps cannot be set'),
  "a player's file cannot say where the mod writes or how far its Lua runs, and is told so")
check(palette.config.history.file == cfg.history.file and palette.config.own_steps == cfg.own_steps
  and palette.config.scale == 1.25, 'those stay as shipped; the rest of the file is used')
write(cfg.own_settings, 'return {}')
enter()

-- Tab walks the lines the chosen row has; Left and Right change the one it is on; Enter sends.
palette.toggle()
settle()
others({ 'Sam Reed' })
palette.toggle()
settle()
palette.pick_tab(1)
settle()
type_in('coal')
check(on_screen('[Give]') ~= nil and on_screen('< Give >') == nil, 'on the list no line under it is the walked one')
palette.step_line(1)
check(on_screen('[Give]') ~= nil, 'and Left or Right change nothing under it')
palette.walk()
check(on_screen('< Give >') ~= nil, 'Tab goes to the actions')
palette.step_line(1)
check(on_screen('< Spawn >') ~= nil, 'where Right is the next action')
palette.walk()
check(on_screen('[Spawn]') ~= nil and on_screen('< ' .. cfg.text.me .. ' >') ~= nil, 'then to who it is for')
palette.step_line(1)
check(on_screen('< Sam Reed >') ~= nil, 'where Right is the next player')
palette.walk()
check(on_screen('[Sam Reed]') ~= nil and on_screen('< 1 >') ~= nil, 'then to how many')
palette.step_line(1)
palette.step_line(1)
check(on_screen('< 10 >') ~= nil, 'where Right is the next amount')
palette.step_line(-1)
check(on_screen('< 5 >') ~= nil, 'and Left the one before')
palette.walk()
check(on_screen('[5]') ~= nil and on_screen('[Spawn]') ~= nil and on_screen('[Sam Reed]') ~= nil,
  'and back to the list, with what was picked kept')
before = #sent
enter()
check(#sent == before + 1 and sent[#sent]:find('@Sam', 1, true) ~= nil and sent[#sent]:find(' 5$') ~= nil
  and sent[#sent]:find('Spawn', 1, true) ~= nil, 'Enter sends what the lines say: ' .. tostring(sent[#sent]))
type_in('slomo')
palette.walk()
palette.walk()
check(on_screen('[Run]') ~= nil and on_screen('< Run >') == nil,
  'a row with no player or amount line has only its actions to walk to, then the list again')

palette.toggle()
settle()
local shell = widgets(G.panel_class)[1]
check(rawget(shell, 'visibility') == G.hidden and loop == nil, 'the key closes it, and the reading stops')
check(not log():find('could not be shown', 1, true) and not log():find(' failed ', 1, true),
  'nothing failed along the way')

-- A game without one of the fonts: what was set in it keeps the cheat panel's font.
do
  local from, find = #made, env.StaticFindObject
  env.StaticFindObject = function(path)
    if path == G.fonts.heading then return object({ gone = true, path = path }) end
    return find(path)
  end
  local second = env.dofile(DIR .. 'palette.lua')
  second.toggle()
  settle()
  local tab_text, field
  for i = from + 1, #made do
    local o = made[i]
    if rawget(o, 'class') == G.text_block and rawget(o, 'text') == '[All]' then tab_text = o end
    if rawget(o, 'class') == G.textbox_class then field = o end
  end
  local tab_font = tab_text and rawget(tab_text, 'font')
  check(tab_font ~= nil and tab_font.FontObject == 1 and tab_font.TypefaceFontName == 'Regular'
    and field ~= nil and rawget(rawget(field, 'font').FontObject, 'path') == G.fonts.body,
    "a font the game has not loaded gives way to the cheat panel's; the other one is still used")
  second.toggle()
  settle()
  env.StaticFindObject = find
end

for _, name in ipairs(kept) do os.remove(file(name)); os.remove(file(name) .. '.new') end
os.remove(host_file)
if failures > 0 then os.exit(1) end
print('console palette: ok')
