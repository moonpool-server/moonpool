-- Moonpool admin palette: one key shows a search over the game's items and commands and the server's
-- commands, and closes it again. The server decides who is an admin and does the work; this mod only
-- shows and sends. Settings, names and messages: config.lua.
local DIR = debug.getinfo(1, 'S').source:gsub('^@', ''):gsub('main%.lua$', '')
local palette = dofile(DIR .. 'palette.lua')
local CFG = palette.config

for _, name in ipairs(CFG.ue4ss.needs) do
  if _G[name] == nil then return palette.say('no_ue4ss', { what = name, since = CFG.ue4ss.since }) end
end

-- A key bound to fn, which runs on the game thread; an error is logged, never thrown into the game.
-- With trace on, each key is logged as it is acted on, so the last line before a crash names it.
local function bind(name, fn, modifier)
  local k = Key[tostring(name):upper()]
  if not k then palette.say('bad_key', { key = name }); return false end
  local function act()
    ExecuteInGameThread(function()
      if CFG.trace then palette.say('key', { what = (modifier and modifier .. '+' or '') .. name }) end
      local ok, err = pcall(fn)
      if not ok then palette.say('error', { error = err }) end
    end)
  end
  if modifier then
    if not ModifierKey[modifier] then palette.say('bad_key', { key = modifier }); return false end
    RegisterKeyBind(k, { ModifierKey[modifier] }, act)
  else
    RegisterKeyBind(k, act)
  end
  return true
end
-- A key of the player's own that UE4SS does not know is said in the log, and the shipped key is used.
if not bind(CFG.key, palette.toggle) then CFG.key = palette.shipped_key; bind(CFG.key, palette.toggle) end
palette.say('ready', { key = CFG.key })
-- A released zip carries its version beside Scripts; a copy a server publishes has none.
do
  local f = io.open(DIR .. '../version.txt', 'r')
  local version = f and f:read('l')
  if f then f:close() end
  if version and version:match('^[%w%.%-]+$') then palette.say('version', { version = version }) end
end
-- The rest do nothing while the palette is hidden, so each key keeps its meaning in the game.
bind(CFG.back_key, palette.back)
bind(CFG.run_key, palette.run)
bind(CFG.edit_key, palette.edit, CFG.edit_modifier)
bind(CFG.walk_key, palette.walk)
for name, step in pairs(CFG.line_keys) do bind(name, function() palette.step_line(step) end) end
bind(CFG.keys_key, palette.toggle_keys)
for name, step in pairs(CFG.target_keys) do
  bind(name, function() palette.step_target(step) end, CFG.action_modifier)
end
for name, step in pairs(CFG.action_keys) do
  bind(name, function() palette.step_action(step) end, CFG.action_modifier)
end
for name, step in pairs(CFG.nav) do bind(name, function() palette.nav(step) end) end
for name, step in pairs(CFG.page_keys) do bind(name, function() palette.nav(step * CFG.page_rows) end) end
bind(CFG.click_key, palette.click)
for n, name in ipairs(CFG.tab_number_keys) do
  if CFG.tabs[n] then bind(name, function() palette.pick_tab(n) end, CFG.tab_number_modifier) end
end
-- The server's answers: its notification to this player, read (header and text, nothing written) and
-- handed to the palette on the game thread. Registered here, once, at load.
if CFG.answers then
  local ok, err = pcall(RegisterHook, CFG.game.notify, function(_, data)
    local header, text = '', ''
    pcall(function()
      local d = data:get()
      header = d.HeaderText:ToString()
      text = d.Text:ToString()
    end)
    ExecuteInGameThread(function() pcall(palette.answer, header, text) end)
  end)
  if not ok then palette.say('no_answers', { error = err }) end
end
