-- The admin palette: one search over the game's items, the game's commands, the server's commands,
-- the lines run before and a player's own rows, with the actions each row offers. Built inside the
-- game's own cheat panel, whose parts are hidden, so the game's menu handling still applies. Loaded
-- by main.lua, which binds the keys. Every name of the game's and every message is in config.lua.
local DIR = debug.getinfo(1, 'S').source:gsub('^@', ''):gsub('palette%.lua$', '')
local CFG = dofile(DIR .. 'config.lua')
local route = dofile(DIR .. 'route.lua')
local catalog = dofile(DIR .. 'catalog.lua')
local SHIPPED_KEY = CFG.key
local function say(key, v) print(CFG.log.tag .. route.fill(CFG.log[key], v) .. '\n') end
-- Where the player's files and the palette's own are kept: the launcher's folder when there is one,
-- else this mod's folder (Lua here can make no folder).
local function can_write(folder)
  local f = io.open(folder .. CFG.write_test, 'a')
  if f then f:close(); os.remove(folder .. CFG.write_test) end
  return f ~= nil
end
local HOME = (os.getenv('LOCALAPPDATA') or '') .. CFG.home
if not can_write(HOME) then HOME = DIR .. '..' end
say('files', { folder = HOME })
-- A file written whole: to a name beside it first, so a write that is cut short leaves the old file.
-- The old file is moved aside while the new one takes its place and put back if that fails (a rename
-- here does not replace a file that exists). True when it was written.
local function write_whole(path, text)
  local ok = pcall(function()
    local f = assert(io.open(path .. '.new', 'w'))
    assert(f:write(text))
    assert(f:close())
    os.remove(path .. '.old')
    local had = os.rename(path, path .. '.old')
    if not os.rename(path .. '.new', path) then
      if had then os.rename(path .. '.old', path) end
      error('not renamed')
    end
    os.remove(path .. '.old')
  end)
  return ok
end
-- A player's own file, or the server's command list, for the table it returns (route.load_values).
-- What is wrong with one is logged and kept in problems, which the palette shows at each opening.
local problems = {}
local function problem(why) problems[#problems + 1] = why; say('own_bad', { error = why }) end
local function values(path)
  local t, err = route.load_values(path, CFG.own_steps)
  if err then problem(err) end
  return t
end
-- The settings in use: the shipped ones, then what the Settings rows set (prefs), then the player's
-- own file, which wins. own is that file's table, so a row can say when the file decides its setting.
local prefs, own = {}, {}
local function lay_on(settings)
  for _, file in ipairs({ CFG.own_prefs, CFG.own_settings }) do
    local refused, t = {}, values(HOME .. file)
    -- Where the mod's files are and how far a file's Lua may run are not a file's to say.
    for _, path in ipairs(settings.locked) do
      if route.unset(t, path) then refused[#refused + 1] = route.fill(settings.text.locked, { name = path }) end
    end
    route.merge(settings, t, refused, settings.limits)
    for _, why in ipairs(refused) do problem(file:match('([^\\]+)$') .. ': ' .. why) end
    if file == CFG.own_prefs then prefs = t or {} else own = t or {} end
  end
end
lay_on(CFG)
local G, C = CFG.game, route.colours(CFG)
catalog.words = CFG.words

local function valid(o)
  local ok, v = pcall(function() return o ~= nil and o:IsValid() end)
  return ok and v == true
end

-- A game call, tried up to CFG.tries times. One that needed more than one try is logged once.
local retried = {}
local function call(what, fn)
  local err
  for n = 1, CFG.tries do
    local ok, r = pcall(fn)
    if ok then
      if n > 1 and not retried[what] then retried[what] = true; say('retried', { what = what, tries = n }) end
      return true, r
    end
    err = r
  end
  say('failed', { what = what, tries = CFG.tries, error = err })
  return false
end
-- A game function called through the function object itself: looked up by name it fails for
-- functions of some base classes on this build.
local functions = {}
local function ucall(obj, path, ...)
  local fn = functions[path] or StaticFindObject(path)
  if not valid(fn) then say('missing', { what = path }); return false end
  functions[path] = fn
  local args = { ... }
  return call(path, function() return obj:CallFunction(fn, table.unpack(args)) end)
end
local function live(class)
  local out = {}
  for _, o in ipairs(FindAllOf(class) or {}) do
    if valid(o) and not o:GetFullName():find(G.template_prefix, 1, true) then out[#out + 1] = o end
  end
  return out
end
local function ms_since(t) return math.floor((os.clock() - t) * 1000 + 0.5) end
local function trace(what, t) if CFG.trace then say('timing', { what = what, ms = ms_since(t) }) end end

-- ---- the rows ----------------------------------------------------------------------------------

local recent = {}
local recent_file = HOME .. CFG.history.file
pcall(function()
  for l in io.lines(recent_file) do
    if #recent >= CFG.history.keep then break end
    recent[#recent + 1] = l:sub(1, CFG.history.line_max)
  end
end)
local function keep_recent() write_whole(recent_file, table.concat(recent, '\n') .. (#recent > 0 and '\n' or '')) end
local function remember(ran)
  recent = route.remember(recent, ran, CFG.history.keep)
  keep_recent()
end
-- The pinned rows' keys in the order they were pinned, and each one's place in that order.
local pins, pin_rank = {}, {}
local pins_file = HOME .. CFG.pins.file
local function rank_pins()
  pin_rank = {}
  for i, key in ipairs(pins) do pin_rank[key] = i end
end
do
  local f = io.open(pins_file, 'r')
  if f then pins = route.pins(f:read(CFG.pins.read_max), CFG.pins.keep); f:close() end
  rank_pins()
end

local host = values(DIR .. CFG.host_commands)
if host and host.protocol ~= CFG.host_protocol then
  say('host_protocol', { got = tostring(host.protocol), want = CFG.host_protocol })
  host = nil
end
local WORD = (host and host.word) or CFG.word

-- The game's own command names (lowercase -> name) and each one's parameters ({ name, kind }) for its
-- signature: every function a cheat manager class owns. They are read at the first opening, a part
-- per frame, from the game's functions themselves and not by walking the class (ForEachFunction,
-- GetSuperStruct), which crashes the loader on some builds of the game. Nil until read, or when none
-- was found.
local commands, params = nil, {}
local function game_commands() return commands end
local function add_command(out, fn)
  local owner = fn:GetOuter()
  if not (valid(owner) and owner:GetFName():ToString():find(G.cheat_owner, 1, true)) then return end
  local name = fn:GetFName():ToString()
  if out[name:lower()] then return end
  out[name:lower()] = name
  local list = {}
  pcall(function() fn:ForEachProperty(function(p)
    local pname, pclass = p:GetFName():ToString(), p:GetClass():GetFName():ToString()
    if pname ~= 'ReturnValue' then list[#list + 1] = { name = pname, kind = CFG.kinds[pclass] or pclass } end
  end) end)
  params[name] = list
end
-- A line as typed, as it goes (route.typed). A macro runs on this PC, which sends its lines one by one;
-- the server refuses it whole.
local MACRO_WORD = CFG.run_macro:match('^(%S+)') or ''
local function typed(line) return route.typed(line, game_commands(), WORD, MACRO_WORD) end

-- What the game's data says about each item: name, category, published (and not marked unfinished)
-- and equippable, added to facts. Read for each item at the first opening.
-- An item's category: the last part of its own category tag in the game's data (Item.Category.Tools ->
-- Tools), else the folder its data is in.
local function category_of(asset)
  local tag = ''
  pcall(function() tag = asset[G.item_category][G.tag_name]:ToString() end)
  local last = tag ~= 'None' and tag:match('([%w_]+)$') or nil
  return last or asset:GetFullName():match(CFG.items.category) or ''
end
local function add_fact(facts, asset)
  local id, label = asset:GetFName():ToString(), ''
  pcall(function() label = asset[G.item_label]:ToString() end)
  local ok, published = ucall(asset, G.is_published)
  local finished = true
  for _, p in ipairs(CFG.items.unfinished or {}) do finished = finished and not label:find(p) end
  local eok, equippable = ucall(asset, G.is_equippable)
  facts[id] = { label = label, published = (not ok or published ~= false) and finished,
    equippable = eok and equippable == true,
    category = category_of(asset) }
end

local entries  -- every row but the recent ones, built at the first opening (gather)
local by_command = {}  -- lower case name -> the row of a game or server command (the server's first)
local function own_rows() return catalog.own(values(HOME .. CFG.own_commands)) end
local parts  -- the rows by where they come from, so own rows and settings rows can be read again
local categories = {}  -- the items' categories as rows (catalog.categories)
-- Objects of a class the game keeps (its one list view model, its one list widget, the player's
-- controller), found once: each FindAllOf walks every object in the game, about 30 ms. Found again
-- when one of them is gone, or when fresh is asked for.
local kept = {}
local function known(class, fresh)
  local list = kept[class]
  local ok = list and #list > 0 and not fresh
  for _, o in ipairs(ok and list or {}) do ok = ok and valid(o) end
  if not ok then list = live(class); kept[class] = list end
  return list
end
-- One of the game's own cheat lists, read through the panel's own handler in two frames. open_list
-- runs the handler as a click on the list's button runs it and closes the list again the game's way (a
-- list still active after that is deactivated and hidden, or it would stay on screen behind the
-- palette); it returns what each view model held before, or nil when the list can't be opened. The
-- view model keeps what the handler put in it after the list closes, so take_list reads it on a later
-- frame: the one whose command changed, or one that was not there before (its command; each item's
-- data name, and its title when titles is asked for). Nil when nothing changed.
local function list_command(vm)
  local c = ''
  pcall(function() c = vm[G.list_command]:ToString() end)
  return c
end
local function open_list(pc, panel, def)
  local button
  pcall(function() button = panel[def.button] end)
  if not (def and valid(panel) and valid(button)) then return nil end
  local before = {}
  for _, vm in ipairs(kept[G.list_model] or {}) do
    if valid(vm) then before[vm:GetAddress()] = list_command(vm) end
  end
  local handler = route.fill(G.list_handler, def)
  if not pcall(function() panel[handler](panel, button) end) then return nil end
  local system = StaticFindObject(G.system)
  pcall(function() system:ExecuteConsoleCommand(pc, G.hide_list, pc) end)
  for _, list in ipairs(known(G.list_widget)) do
    local ok, open = ucall(list, G.is_activated)
    if ok and open then ucall(list, G.deactivate) end
    ucall(list, G.set_visibility, G.collapsed)
  end
  return before
end
local function take_list(def, before, titles)
  if not before then return nil end
  local function filled(models)
    for _, vm in ipairs(models) do
      local c = list_command(vm)
      if before[vm:GetAddress()] ~= c then return vm, c end
    end
  end
  local vm, c = filled(known(G.list_model))
  if not vm then vm, c = filled(known(G.list_model, true)) end
  local found
  if vm then
    found = { command = c, items = {} }
    pcall(function()
      local items = vm[G.list_items]
      for i = 1, items:GetArrayNum() do
        local id, title
        pcall(function() id = items[i][G.list_id]:ToString() end)
        if titles then pcall(function() title = items[i][G.list_title]:ToString() end) end
        if id then found.items[#found.items + 1] = { id = id, title = title or id } end
      end
    end)
  end
  if CFG.trace then
    say('key', { what = 'list ' .. def.button .. ': ' .. (found and (found.command .. ', ' .. #found.items .. ' items')
      or 'no view model changed') })
  end
  return found
end
-- One item action's list: { label, command, ids }.
local function action_list(want, list)
  local entry = { label = want.label, ids = {}, command = list and list.command }
  for _, it in ipairs(list and list.items or {}) do entry.ids[it.id] = true end
  return entry
end
-- The game's macros, from its own Macro list: { name, id } each and the line that runs one.
local function macros_from(list)
  if not (list and #list.items > 0) then return nil end
  local out = {}
  for _, it in ipairs(list.items) do out[#out + 1] = { name = it.title, id = it.id } end
  return out, catalog.list_line(list.command)
end
local shell_widget, shell_ui, show_reading  -- below, with the palette's layout
local show_tabs, show_hints                 -- below, with the keys
-- Every row but the recent ones: the game's and the server's (parts), the player's own (mine; as
-- they were when it is left out), the Settings rows, the pinned lines. Each can be pinned.
local mine_rows = {}
local function gather(mine)
  mine_rows = mine or mine_rows
  entries = {}
  for _, list in ipairs({ parts[1], parts[2], parts[3], parts[4], mine_rows, catalog.settings(CFG.settings),
    catalog.pinned_lines(pins, CFG.text.pinned_detail) }) do
    for _, e in ipairs(list) do entries[#entries + 1] = e end
  end
  catalog.with_pin(entries)
end
-- Makes the palette and reads every row at the first opening, one piece per frame (catalog.stage), so
-- the game never stops for the whole of it at once. The palette's frame shows as soon as it is made,
-- saying the rows are being read; done runs once entries is filled.
local function prepare(pc, done)
  local t0, longest, steps = os.clock(), 0, 0
  local panel
  local facts, lists, macro_list, macro_line = {}, {}, nil, nil
  local queue = {}
  local function step(what, fn)
    queue[#queue + 1] = function()
      local t = os.clock()
      local ok, err = pcall(fn)
      if not ok then say('error', { error = err }) end
      steps, longest = steps + 1, math.max(longest, ms_since(t))
      trace(what, t)
    end
  end
  step('finding the panel', function() panel = shell_widget(pc) end)
  step('building the palette', function() if panel and shell_ui(panel) then show_reading() end end)
  step('finding the list widget', function() known(G.list_widget) end)
  step('finding the items', function()
    local assets = live(G.item_class)
    for first = 1, #assets, CFG.items_per_step do
      step('reading items', function()
        for i = first, math.min(first + CFG.items_per_step - 1, #assets) do
          if valid(assets[i]) then add_fact(facts, assets[i]) end
        end
      end)
    end
  end)
  step('finding the game functions', function()
    local all, out = FindObjects(0, G.function_class, nil, 0, 0, false) or {}, {}
    for first = 1, #all, CFG.functions_per_step do
      step('reading game commands', function()
        for i = first, math.min(first + CFG.functions_per_step - 1, #all) do
          if valid(all[i]) then pcall(add_command, out, all[i]) end
        end
      end)
    end
    step('keeping the game commands', function()
      if next(out) then commands = out else say('no_commands') end
    end)
  end)
  for n, want in ipairs(CFG.list_actions) do
    local def, before = G.lists[want.list], nil
    lists[n] = { label = want.label, ids = {} }
    step('opening a list', function() before = open_list(pc, panel, def) end)
    step('reading a list', function() lists[n] = action_list(want, take_list(def, before)) end)
  end
  local macro_before
  step('opening the macros', function() macro_before = open_list(pc, panel, G.lists.macro) end)
  step('reading the macros', function()
    macro_list, macro_line = macros_from(take_list(G.lists.macro, macro_before, true))
  end)
  catalog.stage(queue, function(fn) ExecuteInGameThreadWithDelay(CFG.step_gap_ms, fn) end, function()
    local ok, err = pcall(function()
      local from_game = catalog.list_actions(lists)
      if not from_game then say('no_lists') end
      local items = catalog.items(facts, from_game or CFG.item_actions, CFG.items.show_unpublished,
        CFG.items.hidden_categories)
      local game = catalog.game_commands(commands, CFG.text.game_detail, params)
      local server = catalog.host_commands(host)
      local mine = own_rows()
      local macros = catalog.macros(macro_list or CFG.macros, macro_line or CFG.run_macro)
      parts, by_command = { items, server, game, macros }, {}
      categories = catalog.categories(items, CFG.text.category_detail)
      gather(mine)
      for _, list in ipairs({ server, game }) do
        for _, e in ipairs(list) do by_command[e.name:lower()] = by_command[e.name:lower()] or e end
      end
      say('entries', { items = #items, game = #game, server = #server, own = #mine, macros = #macros,
        from = macro_list and 'the game' or 'config.lua' })
      say('prepared', { ms = ms_since(t0), steps = steps, longest = longest })
    end)
    if not ok then say('error', { error = err }) end
    done()
  end)
end
-- The pinned rows and then the lines run before, as rows first in line (newest first) while nothing is
-- typed; a line run before offers Undo when a rule in
-- config.lua knows the line that undoes it.
local function with_recent(recent_tab)
  local all, first = {}, {}
  for i, key in ipairs(pins) do first[key] = i end
  for i, line in ipairs(recent) do
    local key = catalog.line_key(line)
    -- A line that is pinned has its pinned row; the row for running it again shows on Recent only.
    if recent_tab or not pin_rank[key] then
      local acts = { { label = CFG.words.run, line = line } }
      local undo = catalog.opposite(line, CFG.opposites, WORD)
      if undo then acts[2] = { label = CFG.words.undo, line = undo } end
      all[#all + 1] = { key = key, name = line, kind = 'recent', detail = CFG.text.recent_detail,
        actions = acts, args = {} }
      first[key] = first[key] or #pins + i
    end
  end
  catalog.with_pin(all)
  for _, e in ipairs(entries or {}) do all[#all + 1] = e end
  return all, first
end

-- ---- the widgets -------------------------------------------------------------------------------

local shell, shown, ui, font
-- What was made with a size, a colour or a padding of the settings', kept so a change of scale or
-- theme can be laid on again (restyle): texts { widget, size name, colour name }, brushes { widget,
-- colour name }, pads { slot or border, the call that sets it, the padding at scale 1 }.
local styled = { texts = {}, brushes = {}, pads = {}, shapes = {} }
local function make(tree, path)
  local cls = StaticFindObject(path)
  if not valid(cls) then say('missing', { what = path }); return nil end
  local w = StaticConstructObject(cls, tree)
  if valid(w) then return w end
end
-- The game's own menu fonts, found once when the palette is built (faces, by the names in
-- CFG.faces); a size whose font is not loaded keeps the cheat panel's font.
local faces = {}
local function sized(size)
  local face = faces[CFG.faces[size]]
  local points = math.floor(CFG.sizes[size] * CFG.scale + 0.5)
  if face then return { FontObject = face.object, TypefaceFontName = face.typeface, Size = points } end
  return { FontObject = font.FontObject, TypefaceFontName = font.TypefaceFontName, Size = points }
end
local function set_color(t, color)
  if valid(t) then ucall(t, G.set_text_color, { SpecifiedColor = color, ColorUseRule = 0 }) end
end
local function text_block(tree, size, color)
  local t = make(tree, G.text_block)
  if not t then return nil end
  if font then ucall(t, G.set_font, sized(size)) end
  set_color(t, C[color])
  styled.texts[#styled.texts + 1] = { t, size, color }
  return t
end
local function brush(border, color)
  ucall(border, G.set_brush_color, C[color])
  styled.brushes[#styled.brushes + 1] = { border, color }
end
-- A border drawn as the game draws its panels: a rounded box, with an outline when the shape has one.
local function rounded(border, shape, again)
  local s = CFG.shapes[shape]
  if not (s and valid(border)) then return end
  if not again then styled.shapes[#styled.shapes + 1] = { border, shape } end
  pcall(function()
    local b = border[G.border_brush]
    local o, r = b.OutlineSettings, s.radius * CFG.scale
    b.DrawAs = G.rounded_box
    o.CornerRadii.X, o.CornerRadii.Y, o.CornerRadii.Z, o.CornerRadii.W = r, r, r, r
    o.RoundingType = G.fixed_radius
    o.Width = s.width or 0
    local c, to = s.outline and C[s.outline] or G.clear, o.Color.SpecifiedColor
    to.R, to.G, to.B, to.A = c.R, c.G, c.B, c.A
    ucall(border, G.set_brush, b)
  end)
end
-- Drawn in capitals, as the game draws its tabs and buttons; the text itself is not changed.
local function caps(t)
  if CFG.caps and valid(t) then ucall(t, G.set_transform, G.to_upper) end
  return t
end
local function scaled(m)
  local k = CFG.scale
  return { Left = m.Left * k, Top = m.Top * k, Right = m.Right * k, Bottom = m.Bottom * k }
end
local function pad(target, setter, m)
  ucall(target, setter, scaled(m))
  styled.pads[#styled.pads + 1] = { target, setter, m }
end
local function set_text(t, s) if valid(t) then ucall(t, G.set_text, FText(s or '')) end end
-- in: the kind of box child goes in (nil a vertical one, true a horizontal one, 'wrap' a wrap box),
-- for the padding call its slot takes.
local function add(box, child, m, in_kind)
  local ok, slot = ucall(box, G.add_child, child)
  if ok and valid(slot) and m then
    local set = in_kind == 'wrap' and G.set_slot_padding_w or in_kind and G.set_slot_padding_h or G.set_slot_padding_v
    pad(slot, set, m)
  end
end
local function margin(l, t, r, b) return { Left = l, Top = t, Right = r or l, Bottom = b or t } end
-- Where the palette sits and how tall its list may be, from the settings in use.
local function place()
  local at = CFG.layout
  if valid(ui.frame_slot) then
    ucall(ui.frame_slot, G.set_anchors,
      { Minimum = { X = at.left, Y = at.top }, Maximum = { X = at.right, Y = at.top } })
  end
  ucall(ui.sized_box, G.set_max_height, CFG.list_height * CFG.scale)
end

-- The shell: the game's cheat panel, made once (or one an earlier load of this script left taken
-- over), every part of it hidden, the palette added to its canvas.
local function build_ui(w)
  local tree, root
  pcall(function() tree = w[G.tree]; root = tree[G.root] end)
  local canvas_cls = StaticFindObject(G.canvas)
  if not (valid(root) and valid(canvas_cls) and root:IsA(canvas_cls)) then
    say('no_part', { what = 'the game panel has no canvas at its root' }); return nil
  end
  -- The font of the game's own command line, so the palette's text looks like the game's.
  local ok, count = ucall(root, G.child_count)
  local function find(widget, want)
    if widget:GetFName():ToString() == want then return widget end
    local container = StaticFindObject('/Script/UMG.PanelWidget')
    if not widget:IsA(container) then return nil end
    local got, n = ucall(widget, G.child_count)
    for i = 0, (got and n or 0) - 1 do
      local has, c = ucall(widget, G.child_at, i)
      local found = has and valid(c) and find(c, want)
      if found then return found end
    end
  end
  local label = find(root, G.font_from)
  pcall(function() font = label[G.label_font] end)
  for name, path in pairs(G.fonts) do
    pcall(function()
      local object = StaticFindObject(path)
      if valid(object) then faces[name] = { object = object, typeface = FName(G.typeface) } end
    end)
  end
  for i = 0, (ok and count or 0) - 1 do
    local got, child = ucall(root, G.child_at, i)
    if got and valid(child) then ucall(child, G.set_visibility, G.collapsed) end
  end

  local u = { rows = {} }
  u.frame = make(tree, G.border)
  local col = make(tree, G.vertical)
  if not (u.frame and col) then return nil end
  brush(u.frame, 'surface')
  rounded(u.frame, 'frame')
  pad(u.frame, G.set_border_padding, margin(CFG.padding, CFG.padding))
  ucall(u.frame, G.set_content, col)
  local placed, slot = ucall(root, G.add_to_canvas, u.frame)
  if placed and valid(slot) then
    u.frame_slot = slot
    ucall(slot, G.set_alignment, { X = 0.0, Y = 0.0 })
    ucall(slot, G.set_auto_size, true)
    ucall(slot, G.set_offsets, { Left = 0.0, Top = 0.0, Right = 0.0, Bottom = 0.0 })
    ucall(slot, G.set_z, 10)
  end

  local tabs = make(tree, G.wrap_box)  -- the tabs go onto a second line when they do not fit on one
  local title = text_block(tree, 'title', 'accent')
  set_text(title, CFG.text.title)
  add(tabs, title, margin(0, 0, 18, 0), 'wrap')
  u.tabs = {}
  -- Tabs, actions and rows each sit in a border of their own: the border is what reports the mouse
  -- over it (IsHovered), so a click can find its target.
  local function hit_area(content, m)
    local b = make(tree, G.border)
    if not b then return nil end
    ucall(b, G.set_visibility, G.clickable)
    brush(b, 'row')
    rounded(b, 'chip')
    pad(b, G.set_border_padding, m or margin(0, 0))
    ucall(b, G.set_content, content)
    return b
  end
  u.tab_areas = {}
  for i, tab in ipairs(CFG.tabs) do
    local t = caps(text_block(tree, 'small', 'muted'))
    set_text(t, tab.label)
    u.tab_areas[i] = hit_area(t, margin(4, 2))
    add(tabs, u.tab_areas[i], margin(0, 1, 6, 0), 'wrap')
    u.tabs[i] = t
  end
  u.count = text_block(tree, 'small', 'muted')
  add(tabs, u.count, margin(0, 3, 0, 0), 'wrap')
  add(col, tabs, margin(0, 0, 0, 10))

  local field = make(tree, G.border)
  u.box = make(tree, G.textbox_class)
  if not (field and u.box) then return nil end
  brush(field, 'field')
  rounded(field, 'field')
  pad(field, G.set_border_padding, margin(10, 6))
  ucall(field, G.set_content, u.box)
  if font then ucall(u.box, G.textbox_font, sized('field')) end
  -- The typed text is white in its style, set before the game draws it, and takes its colour from the
  -- border around it: a style changed later is not drawn, the border's content colour is.
  pcall(function() u.box[G.textbox_style][G.style_color] = { SpecifiedColor = G.white, ColorUseRule = 0 } end)
  u.field = field
  ucall(field, G.set_content_color, C.text)
  add(col, field, margin(0, 0, 0, 8))

  -- The rows scroll in the engine's own scroll box (mouse wheel and scrollbar), at most
  -- list_height tall; up to max_rows rows are made once and reused for each search.
  local sized_box, scroll = make(tree, G.size_box), make(tree, G.scroll_box)
  if not (sized_box and scroll) then return nil end
  u.sized_box = sized_box
  ucall(sized_box, G.set_content, scroll)
  add(col, sized_box)
  u.scroll = scroll
  for i = 1, CFG.max_rows do
    local row = make(tree, G.border)
    local lines = make(tree, G.vertical)
    local name = text_block(tree, 'row', 'text')
    local detail = text_block(tree, 'detail', 'dim')
    if not (row and lines and name and detail) then return nil end
    brush(row, 'row')
    rounded(row, 'row')
    pad(row, G.set_border_padding, margin(10, 4))
    ucall(row, G.set_content, lines)
    add(lines, name)
    add(lines, detail)
    ucall(scroll, G.add_child, row)
    u.rows[i] = { frame = row, name = name, detail = detail }
  end
  -- How the chosen command is written: its parameters, under the list.
  u.signature = text_block(tree, 'row', 'accent')
  add(col, u.signature, margin(0, 8, 0, 0))
  -- The chosen row's actions, one label each so a click can pick one.
  local acts = make(tree, G.horizontal)
  u.acts, u.act_areas = {}, {}
  for i = 1, CFG.max_actions do
    u.acts[i] = caps(text_block(tree, 'row', 'muted'))
    u.act_areas[i] = hit_area(u.acts[i], margin(6, 2))
    add(acts, u.act_areas[i], margin(0, 0, 10, 0), true)
  end
  add(col, acts, margin(0, 8, 0, 0))
  -- Who an item is for: the player, each other player in the game's own player list, everyone.
  -- It wraps, so every player has a place to click.
  local for_row = make(tree, G.wrap_box)
  u.for_row, u.targets, u.target_areas = for_row, {}, {}
  local for_label = text_block(tree, 'small', 'muted')
  set_text(caps(for_label), CFG.text.for_label)
  add(for_row, for_label, margin(0, 3, 8, 0), 'wrap')
  for i = 1, CFG.max_targets do
    u.targets[i] = text_block(tree, 'small', 'muted')
    u.target_areas[i] = hit_area(u.targets[i], margin(6, 2))
    add(for_row, u.target_areas[i], margin(0, 0, 6, 2), 'wrap')
  end
  add(col, for_row, margin(0, 6, 0, 0))
  -- Collapsed from the start, before the panel is first laid out: the first opening has the game's
  -- own lists to build, and these two lines are empty until a row that has them is chosen.
  ucall(for_row, G.set_visibility, G.collapsed)
  -- How many of an item: a click picks one of the amounts in the settings; a number typed wins.
  local amount_row = make(tree, G.wrap_box)
  u.amount_row, u.amounts, u.amount_areas = amount_row, {}, {}
  local amount_label = text_block(tree, 'small', 'muted')
  set_text(caps(amount_label), CFG.text.amount_label)
  add(amount_row, amount_label, margin(0, 3, 8, 0), 'wrap')
  for i = 1, #CFG.amounts do
    u.amounts[i] = text_block(tree, 'small', 'muted')
    u.amount_areas[i] = hit_area(u.amounts[i], margin(6, 2))
    add(amount_row, u.amount_areas[i], margin(0, 0, 6, 2), 'wrap')
  end
  add(col, amount_row, margin(0, 4, 0, 0))
  ucall(amount_row, G.set_visibility, G.collapsed)
  u.preview = text_block(tree, 'small', 'muted')
  ucall(u.preview, G.set_wrap, true)  -- a long line goes onto a second one, not past the frame
  add(col, u.preview, margin(0, 4, 0, 0))
  -- What was sent, and the server's answer under it: wrapped, one line per line of the answer.
  u.receipt = text_block(tree, 'small', 'accent')
  ucall(u.receipt, G.set_wrap, true)
  add(col, u.receipt, margin(0, 6, 0, 0))
  u.answer_area = make(tree, G.border)
  u.answer = text_block(tree, 'small', 'text')
  if not (u.answer_area and u.answer) then return nil end
  ucall(u.answer, G.set_wrap, true)
  brush(u.answer_area, 'field')
  pad(u.answer_area, G.set_border_padding, margin(8, 5))
  ucall(u.answer_area, G.set_content, u.answer)
  ucall(u.answer_area, G.set_visibility, G.collapsed)
  add(col, u.answer_area, margin(0, 4, 0, 0))
  -- The keys along the bottom: a word and the key in a box each.
  local hints = make(tree, G.wrap_box)  -- wraps onto a second line when the panel is narrow
  u.hints = {}
  for _, h in ipairs(CFG.hints) do
    local group = make(tree, G.horizontal)  -- one hint, kept on one line
    local word = text_block(tree, 'small', 'text')
    set_text(caps(word), h.label .. ' (')
    add(group, word, margin(0, 3, 4, 0), true)
    local cap = text_block(tree, 'small', 'accent')
    set_text(cap, route.hint(h.key, CFG, { tabs = #CFG.tabs }))
    local frame = make(tree, G.border)
    brush(frame, 'key')
    rounded(frame, 'chip')
    pad(frame, G.set_border_padding, margin(5, 1))
    ucall(frame, G.set_content, cap)
    add(group, frame, margin(0, 1, 4, 0), true)
    local close = text_block(tree, 'small', 'text')
    set_text(close, ')')
    add(group, close, margin(0, 3, 0, 0), true)
    add(hints, group, margin(0, 0, 16, 2), 'wrap')
    -- Written again, and shown or not, at each opening (show_hints).
    u.hints[#u.hints + 1] = { group = group, cap = cap, key = h.key, core = h.core, needs = h.needs }
    if not h.core then ucall(group, G.set_visibility, G.collapsed) end
  end
  add(col, hints, margin(0, 8, 0, 0))
  return u
end

-- The game's panel widget, found or made, hidden; the shell already made when there is one.
function shell_widget(pc)
  if valid(shell) and ui then return shell end
  local w = live(G.panel_class)[1]
  if not w then
    local cls = StaticFindObject(G.panel)
    if not valid(cls) then say('missing', { what = G.panel }); return nil end
    local lib = StaticFindObject(G.widgets)
    local made
    made, w = call(G.panel, function() return lib:Create(pc, cls, pc) end)
    if not made or not valid(w) then say('not_made'); return nil end
    call(G.panel, function() w:AddToViewport(G.layer) end)
  end
  ucall(w, G.deactivate)
  ucall(w, G.set_visibility, G.hidden)
  return w
end
-- The palette's own widgets, built into w once.
function shell_ui(w)
  if valid(shell) and ui then return shell end
  ui = build_ui(w)
  if not ui then return nil end
  place()
  shell, shown = w, false
  return w
end
-- While the rows are read at the first opening: the palette's frame and one line, taking no input.
function show_reading()
  for _, r in ipairs(ui.rows) do ucall(r.frame, G.set_visibility, G.collapsed) end
  ucall(ui.for_row, G.set_visibility, G.collapsed)
  set_text(ui.receipt, CFG.text.reading)
  set_color(ui.receipt, C.muted)
  ucall(shell, G.set_visibility, G.shown)
end
local function make_shell(pc)
  local w = shell_widget(pc)
  return w and shell_ui(w)
end

-- ---- what it shows -----------------------------------------------------------------------------

local query, tab, found, chosen, action = nil, 1, {}, 1, 1
local nobody  -- what is wrong with a name typed after @ (no player, or several), said in place of the preview
local empty_tab = {}  -- tabs with nothing in them, not shown
local targets, target = {}, 1  -- who an item is for: { label, who } each, who nil for the player
local target_slots = {}        -- the ones the For line shows now (catalog.target_slots)
local amount, amount_for       -- how many of an item, picked on the amount line, and that item's key
-- The players now in the game, from its own player list (this player first, as "me"), then everyone.
local function read_targets(pc)
  local out, mine = { { label = CFG.text.me } }, nil
  -- Others are reached through a Moonpool server's console: without one (no host-commands.lua) the
  -- player is the only target, and the line is not shown.
  if type(host) ~= 'table' then return out end
  pcall(function() mine = pc.PlayerState end)
  local state = FindFirstOf(G.game_state)
  local list
  if valid(state) then pcall(function() list = state[G.player_array] end) end
  pcall(function()
    for i = 1, list:GetArrayNum() do
      local ps = list[i]
      if valid(ps) and not (valid(mine) and ps:GetAddress() == mine:GetAddress()) then
        local name
        pcall(function() name = ps[G.player_name]:ToString() end)
        if name and name ~= '' then out[#out + 1] = { label = name, who = name } end
      end
    end
  end)
  out[#out + 1] = { label = CFG.text.everyone, who = CFG.everyone_word }
  return out
end
-- What Enter does now (catalog.pending) with the search line as last read, and the count in it.
local function pending(clicked)
  local e = found[chosen]
  local wanted, count = route.count((route.who(query or '', WORD)))
  local typed_count = count
  local picked = e and e.kind == 'item' and amount_for == e.key and amount or nil
  count = count or picked
  -- A player picked for it is named to the server by the first word of the name; when that word
  -- could mean someone else there, nothing is sent.
  local unclear = nobody
  local to = targets[target]
  if not unclear and to and to.who and to.who ~= CFG.everyone_word and catalog.for_anyone(e)
    and not catalog.first_word_clear(targets, target) then
    unclear = route.fill(CFG.text.unclear_named, { name = to.label })
  end
  return catalog.pending({ text = query or '', search = wanted, count = count, entry = e, nobody = unclear,
    action = e and (e.actions[action] or e.actions[1]), clicked = clicked, game = game_commands(), word = WORD,
    host = host, who = targets[target] and targets[target].who, everyone = CFG.everyone_word,
    for_others = CFG.for_others, typed = typed }), picked, typed_count
end
local function chosen_entry() return found[chosen] end
-- The value a Settings row shows: the setting's own, and where it comes from when the player's
-- file decides it (the row then changes nothing).
local function setting_now(row)
  local path = row.change and row.change[1] and row.change[1][1]
  if not path then return nil end
  local held = route.get(own, path) ~= nil
  return route.fill(held and CFG.text.setting_held or CFG.text.setting_now,
    { value = tostring(route.get(CFG, path)), file = CFG.own_settings:match('([^\\]+)$') }), held
end
-- A label as it is drawn: what is chosen (a row, a tab, an action, who it is for) is marked in the
-- text itself (marks in the settings), so colour is not the only sign of it.
local function label(kind, text, on)
  return on and route.fill(CFG.marks[kind], { label = text }) or text
end
local function row_name(e) return label('pinned', e.name, pin_rank[e.key] ~= nil) end
-- Whether the game has a tag on. Asked only where this PC runs the world (single player, or hosting),
-- of the player's own cheat manager; nil when it is not asked or the game does not say.
local function tag_on(tag)
  local pc = known(G.controller)[1]
  if not valid(pc) then return nil end
  local asked, mine = ucall(pc, G.has_authority)
  if not (asked and mine == true) then return nil end
  local cheats
  pcall(function() cheats = pc[G.cheat_manager] end)
  if not valid(cheats) then return nil end
  local got, on = pcall(function() return cheats[G.has_tag](cheats, { TagName = FName(tag) }) end)
  if got and type(on) == 'boolean' then return on end
  return nil
end
-- The chosen row's colour and mark, its actions and what Enter does; the row is scrolled into view.
local marked  -- the row that carries the mark now
local walked, have_lines = 1, {}  -- the line Tab is on (catalog.LINES), and the lines the chosen row has
local function mark()
  if not ui then return end
  for i, r in ipairs(ui.rows) do
    if found[i] then
      ucall(r.frame, G.set_brush_color, i == chosen and C.chosen or C.row)
      if i == chosen or i == marked then
        set_text(r.name, label('row', row_name(found[i]), i == chosen))
        set_color(r.detail, i == chosen and C.text or C.dim)
      end
    end
  end
  marked = chosen
  -- The widget, no animation, just into view (EDescendantScrollDestination 0), no padding.
  if ui.rows[chosen] then ucall(ui.scroll, G.scroll_into_view, ui.rows[chosen].frame, false, 0, 0.0) end
  local e = chosen_entry()
  set_text(ui.signature, catalog.typing(query, WORD, by_command, CFG.text.param_now) or (e and e.signature) or '')
  local acts = e and e.actions or {}
  local has_targets = catalog.for_anyone(e) and #targets > 1
  local act_now = e and (e.actions[action] or e.actions[1])
  local has_amounts = e ~= nil and e.kind == 'item' and not (act_now and act_now.pin)
  have_lines = { action = #acts > 1, target = has_targets, amount = has_amounts }
  if walked > 1 and not have_lines[catalog.LINES[walked]] then walked = 1 end
  local function on_line(name, kind) return catalog.LINES[walked] == name and 'walked' or kind end
  for i, t in ipairs(ui.acts) do
    local a = #acts > 1 and acts[i]
    local name = a and (a.pin and pin_rank[e.key] and CFG.words.unpin or a.label)
    set_text(t, a and label(on_line('action', 'action'), name, i == action) or '')
    set_color(t, i == action and C.text or C.muted)
    ucall(ui.act_areas[i], G.set_brush_color, a and i == action and C.chosen or C.row)
  end
  ucall(ui.for_row, G.set_visibility, has_targets and G.shown or G.collapsed)
  target_slots = has_targets and catalog.target_slots(targets, target, CFG.max_targets, CFG.text.more_targets) or {}
  for i, t in ipairs(ui.targets) do
    local slot = target_slots[i]
    ucall(ui.target_areas[i], G.set_visibility, slot and G.clickable or G.collapsed)
    if slot then
      set_text(t, label(on_line('target', 'target'), slot.label, slot.index == target))
      set_color(t, slot.index == target and C.text or C.muted)
      ucall(ui.target_areas[i], G.set_brush_color, slot.index == target and C.chosen or C.row)
    end
  end
  local p, picked, typed_count = pending()
  -- The amounts: for an item's own actions (not Pin). A typed number is the one in use, marked or not.
  local amount_now = typed_count or picked or 1
  ucall(ui.amount_row, G.set_visibility, has_amounts and G.shown or G.collapsed)
  for i, t in ipairs(ui.amounts) do
    local on = tostring(CFG.amounts[i]) == tostring(amount_now)
    set_text(t, label(on_line('amount', 'target'), tostring(CFG.amounts[i]), on))
    set_color(t, on and C.text or C.muted)
    ucall(ui.amount_areas[i], G.set_brush_color, on and C.chosen or C.row)
  end
  local said = ''
  if p and p.nobody then
    said = p.nobody
  elseif p and p.set then
    said = setting_now(p.set) or ''
  elseif p and p.pin then
    said = pin_rank[p.pin.key] and CFG.text.unpin_preview or CFG.text.pin_preview
  elseif p and p.fill then
    said = CFG.text.fill_preview
  elseif p and p.missing then
    said = route.fill(CFG.text.needs, { arg = p.missing })
  elseif p then
    said = route.fill(CFG.text.preview, { line = p.line })
    local tag = catalog.tag_of(p.line, CFG.tag_lines)
    local on = tag and tag_on(tag)
    if on ~= nil and tag then said = said .. route.fill(on and CFG.text.tag_on or CFG.text.tag_off, { tag = tag }) end
  end
  set_text(ui.preview, said)
end
-- The rows themselves: written once per search.
local function draw()
  if not ui then return end
  for i, t in ipairs(ui.tabs) do
    set_text(t, label('tab', CFG.tabs[i].label, i == tab))
    set_color(t, i == tab and C.amber or C.muted)
  end
  for i, r in ipairs(ui.rows) do
    local e = found[i]
    ucall(r.frame, G.set_visibility, e and G.clickable or G.collapsed)
    if e then
      set_text(r.name, row_name(e))
      set_text(r.detail, e.detail)
      set_color(r.detail, C.dim)
    end
  end
  marked = nil
  ucall(ui.scroll, G.scroll_to_start)
  mark()
end
local function search(text)
  local t = os.clock()
  -- A name after @ picks who it is for, when there is someone to pick and the name is one player's.
  local rest, name = route.who(text, WORD)
  nobody = nil
  if name and name ~= '' and #targets > 1 then
    local i, several = catalog.target_named(targets, name)
    if i then target = i
    else nobody = route.fill(several > 0 and CFG.text.several_named or CFG.text.nobody_named, { name = name }) end
  end
  local wanted, count = route.count(rest)
  local def = CFG.tabs[tab]
  local rows, recent_first = with_recent(def.kind == 'recent')
  rows = catalog.searchable(rows, def.kind, wanted)
  if def.pinned then rows = catalog.only(rows, pin_rank) end
  local list, all, nearly = catalog.search(rows, wanted, CFG.max_rows, def.kind, recent_first)
  -- The Items tab with nothing typed: the categories first, to pick one.
  if def.kind == 'item' and wanted:match('^%s*$') then
    for i, c in ipairs(categories) do table.insert(list, i, c) end
    all = all + #categories
    for i = #list, CFG.max_rows + 1, -1 do list[i] = nil end
  end
  found, chosen, action, walked = list, 1, 1, 1
  local found_text = nearly and CFG.text.found_near or all > #found and CFG.text.found_more
    or all == 1 and CFG.text.found_one or CFG.text.found
  set_text(ui.count, route.fill(found_text, { shown = #found, count = all }))
  draw()
  trace('searching', t)
  return count
end
local function box_text()
  local text = ''
  if ui then pcall(function() text = select(2, ucall(ui.box, G.textbox_get)):ToString() end) end
  return text
end
local function set_box(text) if ui then ucall(ui.box, G.textbox_set, FText(text)) end end
local function focus_box()
  if not ui then return end
  ucall(ui.box, G.keyboard_focus)
  -- CommonUI gives the panel's own focus target the keyboard when it activates, after this runs.
  ExecuteInGameThreadWithDelay(150, function() if shown and ui then ucall(ui.box, G.keyboard_focus) end end)
end

-- The settings in use laid on what is already made: sizes, colours, paddings, place and list height.
local function restyle()
  if not ui then return end
  C = route.colours(CFG)
  for _, t in ipairs(styled.texts) do
    if font then ucall(t[1], G.set_font, sized(t[2])) end
    set_color(t[1], C[t[3]])
  end
  for _, b in ipairs(styled.brushes) do ucall(b[1], G.set_brush_color, C[b[2]]) end
  for _, s in ipairs(styled.shapes) do rounded(s[1], s[2], true) end
  for _, p in ipairs(styled.pads) do ucall(p[1], p[2], scaled(p[3])) end
  if font then ucall(ui.box, G.textbox_font, sized('field')) end
  ucall(ui.field, G.set_content_color, C.text)
  place()
  if shown then draw() end
end
-- Reads the player's files again: the settings (laid on a fresh copy of the shipped ones), the
-- player's own rows. What the game was asked for at the first opening is kept. The keys, and what the
-- palette was built with (fixed in the settings), stay as they were until the game restarts; true
-- comes back when the files now ask for another of those.
local function read_again()
  problems = {}
  local fresh = dofile(DIR .. 'config.lua')
  lay_on(fresh)
  local waits = false
  for _, name in ipairs(CFG.fixed) do
    waits = waits or not route.same(fresh[name], CFG[name])
    fresh[name] = CFG[name]
  end
  for k in pairs(CFG) do if fresh[k] == nil then CFG[k] = nil end end
  for k, v in pairs(fresh) do CFG[k] = v end
  if parts then gather(own_rows()) end
  restyle()
  return waits
end
-- A Settings row: a change to settings the palette keeps (written to its own file and laid on at
-- once), or one of the things only the palette can do. Returns what the receipt says, whether that is
-- a failure, and whether the rows have to be found again.
local function apply_setting(row)
  if row.act == 'read_again' then
    local waits = read_again()
    return #problems > 0 and CFG.text.problems or waits and CFG.text.read_waits or CFG.text.read_again,
      #problems > 0, true
  elseif row.act == 'clear_recent' then
    recent = {}
    keep_recent()
    return CFG.text.cleared, false, true
  elseif row.act == 'clear_pins' then
    pins = {}
    rank_pins()
    write_whole(pins_file, '')
    gather()
    show_tabs()
    return CFG.text.pins_cleared, false, true
  elseif row.act == 'shipped' then
    os.remove(HOME .. CFG.own_prefs)
    read_again()
    return CFG.text.shipped, false, true
  end
  local now, held = setting_now(row)
  if held then return now, true end
  local changes = route.changes(CFG, row.change, CFG.limits)
  if not changes then return CFG.text.setting_edge, true end
  for _, c in ipairs(changes) do
    route.set(prefs, c[1], c[2])
    route.set(CFG, c[1], c[2])
  end
  restyle()
  if not write_whole(HOME .. CFG.own_prefs, route.prefs_text(prefs, CFG.text.prefs_note)) then
    return route.fill(CFG.text.not_kept, { file = CFG.own_prefs:match('([^\\]+)$') }), true
  end
  return route.fill(CFG.text.setting_set, { name = row.name, value = tostring(route.get(CFG, changes[1][1])) })
end

-- What the player looks at, shown when the palette opens.
local function looking_at(pc)
  local comp, actor
  pcall(function() comp = pc[G.interact] end)
  if not valid(comp) then return nil end
  local ok, a = ucall(comp, G.target)
  actor = ok and a
  if not valid(actor) then return nil end
  local got, at = ucall(actor, G.location)
  if not got or not at then return nil end
  local function m(v) return math.floor((v or 0) / 100 + 0.5) end
  local name = actor:GetClass():GetFName():ToString()
  return route.fill(CFG.text.looking, { name = name, x = m(at.X), y = m(at.Y), z = m(at.Z) })
end

-- ---- sending -----------------------------------------------------------------------------------

-- local_run: through the game's own console on this PC (a macro, which sends its lines itself).
local last_sent  -- the line most recently sent, to match the server's answer to it
local function send(pc, line, local_run)
  -- Sent once, never retried: a call that failed after it left would run the line twice.
  local went
  if local_run then
    local system = StaticFindObject(G.system)
    went = valid(system) and pcall(function() system:ExecuteConsoleCommand(pc, line, pc) end)
  else
    went = pcall(function() pc:ServerCheat(line) end)
  end
  if not went then
    say('failed', { what = G.server_cheat, tries = 1, error = line })
    set_text(ui.receipt, route.fill(CFG.log.failed, { what = G.server_cheat, tries = 1, error = line }))
    set_color(ui.receipt, C.failed)
    return false
  end
  last_sent = line
  local undo = catalog.opposite(line, CFG.opposites, WORD)
  set_text(ui.receipt, route.fill(undo and CFG.text.undo or CFG.text.sent, { line = line, undo = undo }))
  set_text(ui.preview, '')  -- the line went: the receipt says what was sent; the preview returns on a move
  set_color(ui.receipt, C.accent)
  ucall(ui.answer_area, G.set_visibility, G.collapsed)  -- the last answer goes; this line's comes under it
  return true
end
-- The rows are found again when the search line changed since it was last read, so what Enter and
-- Tab act on is what the palette shows.
local function read_box()
  local text = box_text()
  if text ~= query then query = text; search(text) end
end
local waiting  -- a line for everyone, sent on a second Enter (catalog.confirm)
-- Enter: what pending() says, which the palette has shown. clicked: the chosen row itself was double
-- clicked, so it goes whatever the search line says.
local function run(clicked)
  if not shown or not ui then return end
  local pc = known(G.controller)[1]
  if not pc then return end
  read_box()
  local p = pending(clicked)
  if not p then return set_box('') end
  if p.nobody then
    set_text(ui.receipt, p.nobody)
    set_color(ui.receipt, C.failed)
    return
  end
  if p.fill then
    set_box(p.fill)
    return focus_box()
  end
  if p.pin then
    local now, on = route.pin(pins, p.pin.key, CFG.pins.keep)
    if on == nil then
      set_text(ui.receipt, route.fill(CFG.text.pins_full, { max = CFG.pins.keep }))
      set_color(ui.receipt, C.failed)
      return
    end
    pins = now
    rank_pins()
    local wrote = write_whole(pins_file, route.pins_text(pins))
    gather()
    show_tabs()
    set_text(ui.receipt, route.fill(not wrote and CFG.text.not_kept or on and CFG.text.pinned or CFG.text.unpinned,
      { name = p.pin.name, file = CFG.pins.file:match('([^\\]+)$') }))
    set_color(ui.receipt, wrote and C.accent or C.failed)
    query = nil  -- found again on the next read: a pinned row moves to the front
    return
  end
  if p.set then
    local said, failed, again = apply_setting(p.set)
    set_text(ui.receipt, said)
    set_color(ui.receipt, failed and C.failed or C.accent)
    local wrong = {}
    for i = 1, math.min(#problems, CFG.answer_lines) do wrong[i] = problems[i] end
    set_text(ui.answer, table.concat(wrong, '\n'))
    ucall(ui.answer_area, G.set_visibility, #wrong > 0 and G.shown or G.collapsed)
    if again then query = nil end  -- found again on the next read: the files may hold other rows
    return
  end
  if p.missing then
    set_text(ui.receipt, route.fill(CFG.text.missing, { arg = p.missing }))
    set_color(ui.receipt, C.muted)
    set_box(p.draft)
    return focus_box()
  end
  if p.confirm then
    local go
    go, waiting = catalog.confirm(waiting, p.line, os.time(), CFG.confirm_s)
    if not go then
      set_text(ui.receipt, route.fill(CFG.text.confirm, { line = p.line }))
      set_color(ui.receipt, C.failed)
      return
    end
  end
  if send(pc, p.line, p.here) then remember(p.keep) end
  if p.typed then set_box('') end
end

-- Tab: the exact line the chosen action would send, into the search line to change before Enter
-- (the line up to the first argument still needed, when one is).
local function edit()
  if not shown or not ui then return end
  read_box()
  local p = found[chosen] and pending(true)
  if p and (p.draft or p.keep) then set_box(p.draft or p.keep) end
  focus_box()
end
-- A tab with nothing in it is not shown: without a Moonpool server the Server tab has no commands,
-- Mine is empty until a player adds rows, Pinned until one is pinned.
function show_tabs()
  empty_tab = catalog.empty_tabs(CFG.tabs, entries, #pins)
  for i, area in ipairs(ui.tab_areas) do
    ucall(area, G.set_visibility, empty_tab[i] and G.collapsed or G.clickable)
  end
  if empty_tab[tab] then tab = 1 end
  show_hints()
end
-- The key hints on screen: the core ones, and after F1 the rest. One whose keys do nothing now (its
-- needs: more than one player to pick from, more than one tab) is left out.
local keys_shown = false
function show_hints()
  local tabs = 0
  for i = 1, #CFG.tabs do tabs = tabs + (empty_tab[i] and 0 or 1) end
  local have = { targets = #targets > 1, tabs = tabs > 1 }
  for _, h in ipairs(ui.hints) do
    set_text(h.cap, route.hint(h.key, CFG, { tabs = tabs }))
    local on = (h.core or keys_shown) and (h.needs == nil or have[h.needs] == true)
    ucall(h.group, G.set_visibility, on and G.shown or G.collapsed)
  end
end
local function toggle_keys()
  if not (shown and ui) then return end
  keys_shown = not keys_shown
  show_hints()
end
-- Ctrl and Up or Down: who an item is for.
local function step_target(step)
  if not shown or #targets == 0 then return end
  target = (target - 1 + step) % #targets + 1
  mark()
end
-- Ctrl and an arrow: the chosen row's next or previous action.
local function step_action(step)
  local e = shown and chosen_entry()
  if not (e and #e.actions > 1) then return end
  action = (action - 1 + step) % #e.actions + 1
  mark()
end
-- Tab: on to the next line the chosen row has, and from the last back to the list.
local function walk()
  if not (shown and ui) then return end
  walked = catalog.walk(walked, have_lines)
  mark()
  focus_box()
end
-- Left or Right on a line under the list: its next or previous choice. On the list they are the
-- search line's own.
local function step_line(step)
  local e = shown and chosen_entry()
  local name = catalog.LINES[walked]
  if not e or name == 'list' then return end
  if name == 'action' then return step_action(step) end
  if name == 'target' then return step_target(step) end
  local _, picked, typed_count = pending()
  amount, amount_for = catalog.step_amount(CFG.amounts, typed_count or picked or 1, step), e.key
  mark()
end
local function nav(step)
  if not shown or #found == 0 then return end
  -- One step up from the first row with nothing typed: the newest line run before goes into the
  -- search line, as Up does in a console.
  if step == -1 and chosen == 1 and box_text() == '' and recent[1] then
    set_box(recent[1])
    return focus_box()
  end
  chosen = math.max(1, math.min(#found, chosen + step))
  action = 1
  mark()
end

-- Alt and a number: that one of the tabs shown.
local function pick_tab(n)
  local i = shown and catalog.nth_shown(empty_tab, #CFG.tabs, n)
  if not i then return end
  tab = i
  query = nil  -- searched again on the next read
end

-- A click highlights: a tab shows it, a row is chosen, an action or a target is picked. A second click
-- on the same row or action sends it, as Enter does.
-- The target is whichever of them has the mouse over it. The game's window holds the mouse while the
-- button is down and nothing reports it then, so the target is looked for until the button is up.
local function hovered(widget)
  local ok, over = ucall(widget, G.is_hovered)
  return ok and over == true
end
-- Two clicks send only when they are two presses in a row: a press on anything else in between,
-- or one that found nothing, makes the next a first click.
local last_click, press, press_now, press_before = nil, 0, 0, -1
local function clicked(key)
  local in_a_row = press_now == press_before + 1
  press_before = press_now
  local twice
  twice, last_click = catalog.double_click(in_a_row and last_click or nil, key, os.clock(), CFG.double_click_s)
  if twice then run(true) end
end
-- True when something was under the mouse.
local function click_at_mouse()
  for i, area in ipairs(ui.tab_areas) do
    -- The search starts empty on the tab clicked, so the mouse alone gets from one list to another.
    if hovered(area) then tab = i; set_box(''); query = nil; last_click = nil; return true end
  end
  for i, r in ipairs(ui.rows) do
    if found[i] and hovered(r.frame) then
      if i ~= chosen then chosen, action = i, 1 end
      mark()
      clicked(found[i].key)
      return true
    end
  end
  for i, area in ipairs(ui.target_areas) do
    local slot = target_slots[i]
    if slot and hovered(area) then
      if slot.index then target = slot.index; mark() end
      last_click = nil  -- a click elsewhere in between: the next one on a row or an action is a first
      return true
    end
  end
  for i, area in ipairs(ui.amount_areas) do
    if hovered(area) then
      local e = chosen_entry()
      amount, amount_for = CFG.amounts[i], e and e.key
      last_click = nil
      mark()
      return true
    end
  end
  local e = chosen_entry()
  for i, area in ipairs(ui.act_areas) do
    if e and e.actions[i] and hovered(area) then
      action = i
      mark()
      clicked(e.key .. ':' .. i)
      return true
    end
  end
  return false
end
-- A newer press ends the looking of an older one, so one press is never two clicks.
local function click(tries, mine)
  if not tries then press = press + 1; mine = press end
  if mine ~= press or not (shown and ui) then return end
  press_now = mine
  if click_at_mouse() then return end
  tries = tries or CFG.click_tries
  if tries > 1 then ExecuteInGameThreadWithDelay(CFG.click_wait_ms, function() click(tries - 1, mine) end) end
end

-- An answer the server sent this player, as the game's notification: shown in the receipt line while
-- the palette shows. main.lua hooks the notification at load; a hook registered later, from a game
-- thread callback, lost its function in UE4SS and crashed the game when the next answer came.
local function answer(header, text)
  if not (shown and ui) or (header == '' and text == '') then return end
  -- Only the answer to the line just sent: the server titles its answer with the line it got. Other
  -- notifications of the game's are left to the game's own card.
  local function plain(t) return tostring(t or ''):match('^%s*(.-)%s*$'):lower() end
  if plain(header) ~= plain(last_sent) then return end
  local lines = {}
  for l in (text .. '\n'):gmatch('([^\r\n]*)\r?\n') do
    if l ~= '' and #lines < CFG.answer_lines then lines[#lines + 1] = l end
  end
  set_text(ui.receipt, header)
  set_color(ui.receipt, C.accent)
  set_text(ui.answer, table.concat(lines, '\n'))
  ucall(ui.answer_area, G.set_visibility, #lines > 0 and G.shown or G.collapsed)
end

-- ---- showing and closing -----------------------------------------------------------------------

local function input_mode(pc, widget, on)
  local lib = StaticFindObject(G.widgets)
  if on then call(G.widgets, function() lib:SetInputMode_GameAndUIEx(pc, widget, 0, false, false) end)
  else call(G.widgets, function() lib:SetInputMode_GameOnly(pc, false) end) end
  pcall(function() pc.bShowMouseCursor = on end)
end
local function give_back(pc)
  input_mode(pc, shell, false)
  for _, part in ipairs(CFG.give_back) do
    local ok, stuck = ucall(pc, part.held)
    if ok and stuck then ucall(pc, part.release); say('gave_back', { what = part.name }) end
  end
end

-- The search line is read every read_ms while the palette shows, and searched again when it changed.
-- The loop runs on the game thread itself (UE4SS's LoopInGameThreadWithDelay): a loop on UE4SS's async
-- thread that queued work for the game thread ten times a second broke a Lua reference now and then,
-- and the game crashed running it. It is cancelled when the palette closes.
local reading
local cursor_said = false
local function follow()
  if reading then return end
  reading = LoopInGameThreadWithDelay(CFG.read_ms, function()
    if not (shown and ui) then return end
    -- CommonUI can set an input mode of its own after the palette opened, and the cursor is gone.
    local pc = known(G.controller)[1]
    local read, cursor = pcall(function() return pc.bShowMouseCursor end)
    if read and cursor == false then
      input_mode(pc, shell, true)
      if not cursor_said then cursor_said = true; say('cursor') end
    end
    -- The search line keeps the keyboard: the game takes it back when its window comes to the front.
    local ok, has = ucall(ui.box, G.has_focus)
    if ok and not has then ucall(ui.box, G.keyboard_focus) end
    local text = box_text()
    if text ~= query then query = text; search(text) end
  end)
end
local function stop_following()
  if reading then pcall(CancelDelayedAction, reading); reading = nil end
end

-- A second press while the first is still being carried out is ignored: opening and closing in the
-- same instant, on a panel only just made, crashed the game.
local busy, preparing = false, false
local toggle
function toggle()
  if busy then return end
  busy = true
  ExecuteInGameThreadWithDelay(CFG.toggle_gap_ms, function() busy = false end)
  local t = os.clock()
  local pc = known(G.controller)[1]
  if not pc then return end
  -- It opens only once the player has a body in the world: the game crashed making the panel while
  -- the world was still loading. Closing needs no body.
  local pawn
  pcall(function() pawn = pc.Pawn end)
  if not shown and not valid(pawn) then return end
  local want = not shown
  -- The first opening makes the palette and reads the rows first, over several frames, and opens when
  -- they are read. A press meanwhile is ignored.
  if want and not entries then
    if preparing then return end
    preparing = true
    local started, err = pcall(prepare, pc, function()
      preparing = false
      local now
      if valid(pc) then pcall(function() now = pc.Pawn end) end
      if valid(shell) and ui and valid(now) and not shown then busy = false; toggle()
      -- The player left the world meanwhile: the frame that said the rows were being read goes.
      elseif valid(shell) and not shown then ucall(shell, G.set_visibility, G.hidden) end
    end)
    if not started then preparing = false; error(err, 0) end
    return
  end
  local w = make_shell(pc)
  if not w then return end
  if want then
    show_tabs()
  end
  if not ucall(w, G.set_visibility, want and G.shown or G.hidden) then return end
  shown = want
  ucall(w, want and G.activate or G.deactivate)
  input_mode(pc, w, want)
  if want then
    set_box('')
    query = nil
    targets, target, amount, amount_for = read_targets(pc), 1, nil, nil
    show_hints()
    -- What was wrong with the player's own files, when something was; else what the player looks at.
    local wrong = {}
    for i = 1, math.min(#problems, CFG.answer_lines) do wrong[i] = problems[i] end
    set_text(ui.receipt, #wrong > 0 and CFG.text.problems or looking_at(pc) or '')
    set_color(ui.receipt, #wrong > 0 and C.failed or C.muted)
    set_text(ui.answer, table.concat(wrong, '\n'))
    ucall(ui.answer_area, G.set_visibility, #wrong > 0 and G.shown or G.collapsed)
    focus_box()
    ExecuteInGameThreadWithDelay(150, function()
      if shown and valid(pc) then input_mode(pc, w, true); focus_box() end
    end)
    last_click = nil
    follow()
    trace('opening', t)
  else
    local system = StaticFindObject(G.system)
    for _, command in ipairs(CFG.close_commands) do
      call(command, function() system:ExecuteConsoleCommand(pc, command, pc) end)
    end
    stop_following()
    give_back(pc)
  end
end
local function back() if shown then toggle() end end

return { toggle = toggle, back = back, nav = nav, run = run, edit = edit, step_action = step_action,
  walk = walk, step_line = step_line,
  step_target = step_target, toggle_keys = toggle_keys,
  click = click, pick_tab = pick_tab, answer = answer, config = CFG, say = say, shipped_key = SHIPPED_KEY }
