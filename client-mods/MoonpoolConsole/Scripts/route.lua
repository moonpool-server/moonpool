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

-- A message with its {names} filled in from values.
function M.fill(template, values)
  return (tostring(template):gsub('{(%w+)}', function(k) return tostring((values or {})[k]) end))
end

-- base with over's values laid on top, table by table: a player's own settings change only the keys
-- they name. A shipped list (a table with [1]) is replaced whole. A value of another type than the
-- shipped one, and a name the shipped settings don't have at the top, are left out and named in refused.
local function merge(base, over, refused, path)
  for k, v in pairs(over) do
    local name, had = path .. tostring(k), base[k]
    if had == nil and path == '' then
      refused[#refused + 1] = name .. ' is not a setting'
    elseif had ~= nil and type(v) ~= type(had) then
      refused[#refused + 1] = name .. ' is a ' .. type(v) .. '; the setting is a ' .. type(had)
    elseif type(v) == 'table' and type(had) == 'table' and had[1] == nil then
      merge(had, v, refused, name .. '.')
    else
      base[k] = v
    end
  end
end
function M.merge(base, over, refused)
  if type(over) == 'table' then merge(base, over, refused or {}, '') end
  return base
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

-- How a key's UE4SS name is written in a hint.
local KEY_WORDS = { RETURN = 'Enter', ESCAPE = 'Esc', TAB = 'Tab', CONTROL = 'Ctrl', ALT = 'Alt', SHIFT = 'Shift',
  LEFT_ARROW = 'Left', RIGHT_ARROW = 'Right', UP_ARROW = 'Up', DOWN_ARROW = 'Down',
  PAGE_UP = 'PgUp', PAGE_DOWN = 'PgDn' }
local function key_word(name) return KEY_WORDS[name] or tostring(name) end
-- A hint's keys, from the settings in use: each {name} in template is that setting's key (for a table
-- of keys and steps, its keys from the lowest step up), or a value of that name in values.
function M.hint(template, settings, values)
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
