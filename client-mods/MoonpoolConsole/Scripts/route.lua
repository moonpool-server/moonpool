-- The palette's decisions, with no game calls: where a typed line goes, the count at the end of a search,
-- the history, messages, settings and a player's own files.
local M = { GAME = 'game', CONSOLE = 'console' }

local function first_word(line) return (tostring(line or ''):match('^%s*(%S+)') or ''):lower() end

-- Where a line typed in the panel goes.
--   M.GAME: one of the game's own commands; the game runs it and sends it to the server itself.
--   M.CONSOLE, text: anything else goes to the server's console, led by the word it listens for.
--   nil: nothing was typed.
-- known: the game's command names in lower case, or nil when they could not be read; then every
-- line goes to the console, which passes a game command through as typed.
function M.route(line, known, word)
  local first = first_word(line)
  if first == '' then return nil end
  if first == tostring(word):lower() then return M.CONSOLE, line end
  if known and known[first] then return M.GAME end
  return M.CONSOLE, word .. ' ' .. line
end

-- A filter with a number at either end is a search and a count: "glass 10", "10 glass" and "glass x10"
-- find Glass, 10 of it. A number alone is a search. Returns
-- the search and the count (nil when there is none).
function M.count(query)
  query = tostring(query)
  local search, n = query:match('^(.-)%s+[xX]?(%d+)[xX]?%s*$')
  if not search or search:match('^%s*$') then n, search = query:match('^%s*[xX]?(%d+)[xX]?%s+(.-)%s*$') end
  n = tonumber(n)
  if not n or n < 1 or not search or search:match('^%s*$') then return query, nil end
  return search, math.floor(n)
end

-- A word that begins with @ in a search names who it is for: "gold 5 @jo" is a search for gold 5, for
-- the player whose name begins with jo. Returns the search without that word, and the name (nil when
-- there is none; the first when there are several). A line led by lead, the server's word, is a line
-- for its console, where @ is the console's own: it comes back whole.
function M.who(query, lead)
  query = tostring(query)
  if (query:match('^%s*(%S+)') or ''):lower() == tostring(lead):lower() then return query, nil end
  local name
  local rest = (' ' .. query):gsub('%s@(%S*)', function(n) name = name or n; return '' end)
  if not name then return query, nil end
  return (rest:match('^%s*(.-)%s*$')), name
end

-- The lines run from the palette, newest first: line goes to the front, once, and the list keeps at
-- most max of them.
function M.remember(recent, line, max)
  line = tostring(line or ''):match('^%s*(.-)%s*$')
  if line == '' then return recent end
  local out = { line }
  for _, l in ipairs(recent or {}) do
    if l ~= line and #out < (max or 50) then out[#out + 1] = l end
  end
  return out
end

-- The pinned rows, as their file holds them: one row's key to a line (item:DA_Gold_ItemType,
-- game:God, line:slomo 1), in the order they were pinned. An empty line and a key held twice are
-- skipped.
function M.pins(text, max)
  local out, seen = {}, {}
  for key in (tostring(text or '') .. '\n'):gmatch('([^\r\n]*)\r?\n') do
    key = key:match('^%s*(.-)%s*$')
    if key ~= '' and not seen[key] and #out < (max or math.huge) then
      seen[key] = true
      out[#out + 1] = key
    end
  end
  return out
end
function M.pins_text(pins)
  return table.concat(pins or {}, '\n') .. (#(pins or {}) > 0 and '\n' or '')
end
-- Pins the row with that key, or takes its pin away when it has one. Returns the new list and
-- whether the row is pinned now; a full list (max) takes no more and gives nil for the second.
function M.pin(pins, key, max)
  local out, had = {}, false
  for _, k in ipairs(pins or {}) do
    if k == key then had = true else out[#out + 1] = k end
  end
  if had or tostring(key):find('[\r\n]') then return out, false end
  if #out >= max then return out, nil end
  out[#out + 1] = key
  return out, true
end

-- A message with its {names} filled in from values.
function M.fill(template, values)
  return (tostring(template):gsub('{(%w+)}', function(k) return tostring((values or {})[k]) end))
end

-- What is wrong with value for the setting name, by limits: name -> { lowest, highest } for a number,
-- or the list of words a text may be. Nil when it is allowed, or when the setting has no limit.
local function outside(limits, name, value)
  local limit = (limits or {})[name]
  if not limit then return nil end
  if type(value) == 'number' and type(limit[1]) == 'number' then
    if value >= limit[1] and value <= limit[2] then return nil end
    return name .. ' is ' .. value .. '; it goes from ' .. limit[1] .. ' to ' .. limit[2]
  end
  for _, word in ipairs(limit) do if word == value then return nil end end
  return name .. ' is ' .. tostring(value) .. '; it is one of ' .. table.concat(limit, ', ')
end
-- base with over's values laid on top, table by table: a player's own settings change only the keys
-- they name. A shipped list (a table with [1]) is replaced whole. A value of another type than the
-- shipped one, a name the shipped settings don't have at the top, and a value outside its limits
-- (limits, as outside reads them) are left out and named in refused.
local function merge(base, over, refused, path, limits)
  for k, v in pairs(over) do
    local name, had = path .. tostring(k), base[k]
    if had == nil and path == '' then
      refused[#refused + 1] = name .. ' is not a setting'
    elseif had ~= nil and type(v) ~= type(had) then
      refused[#refused + 1] = name .. ' is a ' .. type(v) .. '; the setting is a ' .. type(had)
    elseif type(v) == 'table' and type(had) == 'table' and had[1] == nil then
      merge(had, v, refused, name .. '.', limits)
    elseif outside(limits, name, v) then
      refused[#refused + 1] = outside(limits, name, v)
    else
      base[k] = v
    end
  end
end
function M.merge(base, over, refused, limits)
  if type(over) == 'table' then merge(base, over, refused or {}, '', limits) end
  return base
end

-- Whether two settings are the same, table by table.
function M.same(a, b)
  if type(a) ~= 'table' or type(b) ~= 'table' then return a == b end
  for k, v in pairs(a) do if not M.same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
-- The colours in use: the shipped ones (colors) with the chosen theme's laid over them (themes; the
-- theme default has none), the panel's background as solid as opacity says.
function M.colours(settings)
  local out = {}
  for k, v in pairs(settings.colors) do out[k] = v end
  for k, v in pairs((settings.themes or {})[settings.theme] or {}) do out[k] = v end
  local s = out.surface
  out.surface = { R = s.R, G = s.G, B = s.B, A = s.A * (settings.opacity or 1) }
  return out
end

-- Takes a setting out of a table by its path. True when it was there.
function M.unset(settings, path)
  local at, last = settings, nil
  for key in tostring(path):gmatch('[^.]+') do
    if last then at = type(at) == 'table' and at[last] or nil end
    last = key
  end
  if type(at) ~= 'table' or at[last] == nil then return false end
  at[last] = nil
  return true
end
-- A setting by its path ("layout.left"): read, and written (the tables on the way are made).
function M.get(settings, path)
  local at = settings
  for key in tostring(path):gmatch('[^.]+') do
    if type(at) ~= 'table' then return nil end
    at = at[key]
  end
  return at
end
function M.set(settings, path, value)
  local at, last = settings, nil
  for key in tostring(path):gmatch('[^.]+') do
    if last then
      if type(at[last]) ~= 'table' then at[last] = {} end
      at = at[last]
    end
    last = key
  end
  at[last] = value
end

-- What a Settings row changes: { { path, value } } from the settings in use. change is the row's
-- list of { path, step } (a number moves by step) or { path } (a text takes the next of its limit's
-- words, the first after the last). Nil when a number would leave its limits: the row then does
-- nothing, so two that move together (the panel's two sides) never come apart.
function M.changes(settings, change, limits)
  local out = {}
  for _, c in ipairs(change or {}) do
    local path, step = c[1], c[2]
    local now, limit = M.get(settings, path), (limits or {})[path]
    local value
    if step then
      value = math.floor(((tonumber(now) or 0) + step) * 1000 + 0.5) / 1000
    else
      local at = 0
      for i, word in ipairs(limit or {}) do if word == now then at = i end end
      value = (limit or {})[at % #(limit or { 1 }) + 1]
    end
    if value == nil or outside(limits, path, value) then return nil end
    out[#out + 1] = { path, value }
  end
  return out
end

-- The palette's own record of what its Settings rows set, as the Lua file it is read back from:
-- numbers, texts and tables of them, keys in A to Z order so the file is the same for the same values.
local function written(value, indent)
  if type(value) == 'number' then return (string.format('%.4f', value):gsub('0+$', ''):gsub('%.$', '')) end
  if type(value) == 'string' then return string.format('%q', value) end
  if type(value) ~= 'table' then return nil end
  local keys, rows = {}, {}
  for k in pairs(value) do if type(k) == 'string' and k:match('^[%a_][%w_]*$') then keys[#keys + 1] = k end end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local v = written(value[k], indent .. '  ')
    if v then rows[#rows + 1] = indent .. '  ' .. k .. ' = ' .. v .. ',\n' end
  end
  return '{\n' .. table.concat(rows) .. indent .. '}'
end
function M.prefs_text(prefs, note)
  return '-- ' .. tostring(note) .. '\nreturn ' .. written(type(prefs) == 'table' and prefs or {}, '') .. '\n'
end

-- A player's file, for the table it returns. It runs with nothing to call (no libraries: it can't open
-- files or run programs) and is stopped after limit steps, so one that never finishes ends with an
-- error. Returns the table; nil when there is no such file; nil and why (led by the file's name) when
-- it does not compile, throws, runs too long or returns something else.
function M.load_values(path, limit)
  local f = io.open(path, 'r')
  if not f then return nil end
  local source = f:read('a')
  f:close()
  local name = tostring(path):match('([^/\\]+)$') or tostring(path)
  local chunk, err = load(source, '=' .. name, 't', {})
  if not chunk then return nil, err end
  local too_long = {}
  local hook, mask, count = debug.gethook()
  debug.sethook(function() error(too_long, 0) end, '', limit)
  local ok, t = pcall(chunk)
  debug.sethook(hook, mask, count)
  if not ok and t == too_long then return nil, name .. ': stopped after ' .. limit .. ' steps without finishing' end
  if not ok then return nil, type(t) == 'string' and t or name .. ': ' .. tostring(t) end
  if type(t) ~= 'table' then return nil, name .. ': returns no table' end
  return t
end

-- A hint's keys, from the settings in use: each {name} in template is that setting's key (for a table
-- of keys and steps, its keys from the lowest step up), or a value of that name in values. A key is
-- written as settings.key_words has it (RETURN: Enter), else by its UE4SS name.
function M.hint(template, settings, values)
  local function key_word(name) return (settings.key_words or {})[name] or tostring(name) end
  return (tostring(template):gsub('{([%w_]+)}', function(k)
    local v = (values or {})[k]
    if v == nil then v = settings[k] end
    if type(v) ~= 'table' then return key_word(v) end
    local names = {}
    for name in pairs(v) do names[#names + 1] = name end
    table.sort(names, function(a, b) return v[a] < v[b] end)
    for i, name in ipairs(names) do names[i] = key_word(name) end
    return table.concat(names, ' ')
  end))
end

-- A line as typed, as it goes: one of the game's commands as it is, a macro (macro_word) through the
-- game's console on this PC, anything else for the server's console. Nil when nothing was typed.
function M.typed(line, known, word, macro_word)
  local first = first_word(line)
  if first ~= '' and first == tostring(macro_word):lower() then return { line = line, here = true } end
  local where, text = M.route(line, known, word)
  if not where then return nil end
  return { line = where == M.CONSOLE and text or line }
end

return M
