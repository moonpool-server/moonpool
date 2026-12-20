-- The in-game admin console: one line in, reply lines and console lines to run out. Pure Lua, no
-- game calls: the caller passes the live data (players, items, commands, tags) and runs
-- what comes back. Every word and reply comes from the catalog (console.json); this file only
-- parses, matches and plans. Admin rights are checked by the caller, before this runs.
local fzy = require('fzy_lua')
local protocol = require('protocol')
local M = {}

local function lower(s) return (tostring(s or '')):lower() end

-- Words, with "double quotes" keeping spaces; each word remembers whether it was quoted.
function M.tokens(text)
  local out, i, s = {}, 1, tostring(text or '')
  while i <= #s do
    local c = s:sub(i, i)
    if c:match('%s') then
      i = i + 1
    elseif c == '"' then
      local j = s:find('"', i + 1, true) or (#s + 1)
      out[#out + 1] = { text = s:sub(i + 1, j - 1), quoted = true }
      i = j + 1
    else
      local j = s:find('[%s"]', i) or (#s + 1)
      out[#out + 1] = { text = s:sub(i, j - 1), quoted = false }
      i = j
    end
  end
  return out
end

-- An alias -> name map from {name = {aliases...}} or {name = {aliases = {...}}}.
local function aliases(t)
  local map = {}
  for name, v in pairs(t or {}) do
    map[lower(name)] = name
    for _, a in ipairs(v.aliases or v) do map[lower(a)] = name end
  end
  return map
end

-- The host's own catalog over the shipped one: an object such as commands merges key by key, anything
-- else replaces, so a list such as deny is replaced whole, an empty one included.
function M.merge(cat, own)
  for k, v in pairs(own) do
    local base = cat[k]
    if type(v) == 'table' and type(base) == 'table' and #base == 0 and next(base) ~= nil then
      for kk, vv in pairs(v) do base[kk] = vv end
    else
      cat[k] = v
    end
  end
  return cat
end

function M.new(catalog)
  return { cat = catalog, pending = {}, spawns = {},
    verbs = aliases(catalog.verbs), commands = aliases(catalog.commands), kinds = aliases(catalog.kinds),
    targets = aliases(catalog.targets) }
end

-- A reply line from the catalog's template; a missing key shows as itself, and a test catches it.
function M.msg(st, key, vars)
  local t = st.cat.messages and st.cat.messages[key]
  if not t then return '?' .. key end
  return (t:gsub('{(%w+)}', function(k) return vars and vars[k] ~= nil and tostring(vars[k]) or '' end))
end

-- Entries {id, name} of one kind that match the query, best first: an exact id or name wins alone,
-- then a unique prefix of the name, then fzy's ranking.
function M.match(entries, query)
  local q = lower(query)
  local exact, prefix, fuzzy = {}, {}, {}
  for _, e in ipairs(entries or {}) do
    local n, id = lower(e.name), lower(e.id)
    if n == q or id == q then exact[#exact + 1] = e
    elseif n:sub(1, #q) == q then prefix[#prefix + 1] = e
    elseif fzy.has_match(q, n) or fzy.has_match(q, id) then
      local sc = math.max(fzy.has_match(q, n) and fzy.score(q, n) or -math.huge,
        fzy.has_match(q, id) and fzy.score(q, id) or -math.huge)
      fuzzy[#fuzzy + 1] = { e = e, score = sc }
    end
  end
  if #exact > 0 then return exact end
  if #prefix > 0 then return prefix end
  table.sort(fuzzy, function(a, b) return a.score > b.score end)
  local out = {}
  for _, f in ipairs(fuzzy) do out[#out + 1] = f.e end
  return out
end

local function rows(st, list, key, extra)
  local lines, max = {}, st.cat.max_lines or 12
  for i, e in ipairs(list) do
    if i > max then
      lines[#lines + 1] = M.msg(st, 'more', { count = #list - max })
      break
    end
    local vars = { name = e.name, id = e.id, eos = e.eos, ping = e.ping, tag = e.name }
    for k, v in pairs(extra or {}) do vars[k] = v end
    lines[#lines + 1] = M.msg(st, key, vars)
  end
  return lines
end

local function names(list, max)
  local out = {}
  for i, e in ipairs(list) do
    if i > max then break end
    out[#out + 1] = e.name
  end
  return table.concat(out, ', ')
end

-- Several things match: take the first when the catalog says so, else ask, numbered, and remember
-- the line so a bare number answers it.
local function choose(st, req, found, query)
  if st.cat.on_ambiguous == 'first' then return found[1].id end
  local list, max = {}, math.min(#found, st.cat.max_choices or 6)
  for i = 1, max do list[#list + 1] = i .. ' ' .. found[i].name end
  st.pending[req.sender.key or req.sender.name] = { text = req.text, query = lower(query), found = found, max = max }
  return nil, M.msg(st, 'choose', { query = query, choices = table.concat(list, '  ') })
end

-- One value of a kind for a typed query: the id, or nil and the reply that says why.
local function resolve(st, game, kind, query, req)
  local forced = req.forced and req.forced[lower(query)]
  if forced then return forced end
  local found = M.match(game.list(kind), query)
  if #found == 1 then return found[1].id end
  if #found == 0 then return nil, M.msg(st, 'no_match', { kind = kind, query = query }) end
  return choose(st, req, found, query)
end

local function denied(st, line)
  local word = lower(line:match('^%s*(%S+)') or '')
  for _, pat in ipairs(st.cat.deny or {}) do
    local p = lower(pat)
    if (p:sub(-1) == '*' and word:sub(1, #p - 1) == p:sub(1, -2)) or word == p then return word end
  end
end

-- Why a line may not run, or nil: it carries more than one command (protocol.one_command), or the
-- deny list names its first word.
local function refused(st, line)
  if not protocol.one_command(line) then return M.msg(st, 'chained') end
  local word = denied(st, line)
  if word then return M.msg(st, 'denied', { word = word }) end
end

-- A line the game's own screens wrote (a button, a pick from a list): already exact, so it runs for
-- its sender as it is. Only the one-command rule and the deny list apply.
function M.exact(st, req)
  local out = { lines = {}, runs = {} }
  local why = refused(st, tostring(req.text or ''))
  if why then out.lines[1] = why; return out end
  out.runs[1] = { player = req.sender.name, line = req.text }
  return out
end

-- A line that ran for a player: when it is one of the game's spawn commands (undo.verbs) and names
-- an item whose data says what it puts in the world (game.class_of), that is remembered, newest
-- last, so undo can take it out again. key: the player's stable key.
function M.spawned(st, key, line, game)
  local tokens = M.tokens(line)
  local undo = st.cat.undo or {}
  local is_spawn = false
  local first = tokens[1] and lower(tokens[1].text)
  for _, verb in ipairs(undo.verbs or {}) do is_spawn = is_spawn or first == lower(verb) end
  local class = is_spawn and tokens[2] and game.class_of and game.class_of(tokens[2].text)
  if not class then return nil end
  local mine = st.spawns[key] or {}
  st.spawns[key] = mine
  mine[#mine + 1] = { class = class, name = tokens[2].text }
  while #mine > (undo.keep or 10) do table.remove(mine, 1) end
  return mine[#mine]
end

-- A message one player's game asks the host to pass to other players' games. The game's
-- ExecuteForAll sends a command this way, on a cheat channel, and every game that gets it runs it as
-- its own player: an admin's game would then send it on with an admin's rights. So a message on a
-- cheat channel passes only from an admin, only as one command, and only when the deny list does not
-- name it. The whole message is checked for a second command, not only the part the pattern finds.
-- Returns true to pass, or false and why.
function M.relay(st, channel, text, is_admin)
  local prefix = st.cat.cheat_channel
  if not prefix or tostring(channel):sub(1, #prefix) ~= prefix then return true end
  if not is_admin then return false, 'not an admin' end
  if not protocol.one_command(tostring(text)) then return false, M.msg(st, 'chained') end
  local command = tostring(text):match(st.cat.cheat_message_pattern or '') or tostring(text)
  local why = refused(st, command)
  if why then return false, why end
  return true
end

-- A line that reached the host through the game's own cheat call. One that starts with the console's
-- word (signal_word) is a console line: everything after the word is handled like any other. Any
-- other line is the game's own and runs as it is.
-- Whether a line names one of a shortcut's values by its exact id, as a line the game's own screens
-- wrote does (Give DA_Glass_ItemType 10).
local function names_ids(st, game, command, rest)
  for _, a in ipairs(st.cat.commands[command].args or {}) do
    if a.kind then
      local ids = {}
      for _, e in ipairs(game.list(a.kind) or {}) do ids[e.id] = true end
      for word in rest:gmatch('%S+') do if ids[word] then return true end end
    end
  end
  return false
end

function M.forwarded(st, req, game)
  local word, rest = tostring(req.text or ''):match('^%s*(%S+)%s*(.*)$')
  if word and st.cat.signal_word and lower(word) == lower(st.cat.signal_word) then
    return M.handle(st, { sender = req.sender, text = (rest:gsub('^!', '')) }, game)
  end
  -- A typed shortcut (give 10 glass, !heal all) gets the console's name lookup; a line that already
  -- names exact ids runs as it is.
  local bare = word and lower(word):gsub('^!', '')
  local command = bare and st.commands[bare]
  if command and not names_ids(st, game, command, rest) then
    return M.handle(st, { sender = req.sender, text = bare .. ' ' .. rest }, game)
  end
  return M.exact(st, req)
end

-- Who a line runs as: a list of player names, or nil and a reply.
local function targets(st, game, who, sender)
  local word = st.targets[lower(who)]
  local players = game.list('players')
  if word == 'me' then return { sender.name } end
  if word == 'host' then return { game.host } end
  if word == 'all' then
    local all = {}
    for _, p in ipairs(players) do all[#all + 1] = p.name end
    return all
  end
  local found = M.match(players, who)
  if #found == 1 then return { found[1].name } end
  if #found == 0 then return nil, M.msg(st, 'no_player', { query = who }) end
  return nil, M.msg(st, 'ambiguous', { query = who, matches = names(found, 8) })
end

-- A word right after a shortcut that names who it is for, as in "give john titanium 10": a target word
-- (all, me, host) or the start of exactly one player's name. Nil when the word isn't clearly a player,
-- so it stays part of the item's name.
local function player_word(st, game, word, sender)
  if st.targets[lower(word)] then return targets(st, game, word, sender) end
  if #word < 2 then return nil end
  local hit
  for _, p in ipairs(game.list('players') or {}) do
    if lower(p.name):sub(1, #word) == lower(word) then
      if hit then return nil end
      hit = p.name
    end
  end
  return hit and { hit } or nil
end

-- How a shortcut is typed, from its arguments: give [player] <item> [count].
local function usage(st, command)
  local parts = { command, st.cat.player_arg }
  for _, a in ipairs(st.cat.commands[command].args or {}) do
    parts[#parts + 1] = a.default == nil and '<' .. a.name .. '>' or '[' .. a.name .. ']'
  end
  return table.concat(parts, ' ')
end

local function join(tokens, from)
  local out = {}
  for i = from, #tokens do out[#out + 1] = tokens[i].text end
  return table.concat(out, ' ')
end

local function world_toggle(st, line)
  local word = lower(tostring(line):match('^%s*(%S+)') or '')
  for _, t in ipairs(st.cat.world_toggles or {}) do if word == lower(t) then return true end end
  return false
end

-- req: {sender = {name, key}, text}; game: {list = function(kind) -> {{id, name, ...}}, host = name}.
-- Returns {lines = reply lines, runs = {{player, line}}}.
function M.handle(st, req, game)
  local tokens = M.tokens(req.text)
  local key = req.sender.key or req.sender.name
  local out = { lines = {}, runs = {} }
  local function say(t) for _, l in ipairs(type(t) == 'table' and t or { t }) do out.lines[#out.lines + 1] = l end end

  local picked = tonumber(tostring(req.text or ''):match('^%s*(%d+)%s*$'))
  if picked and st.pending[key] then
    local p = st.pending[key]
    st.pending[key] = nil
    if picked < 1 or picked > p.max then say(M.msg(st, 'no_choice', { count = p.max })); return out end
    return M.handle(st, { sender = req.sender, text = p.text, forced = { [p.query] = p.found[picked].id } }, game)
  end
  if not req.forced then st.pending[key] = nil end

  local who, aimed = { req.sender.name }, false
  local mark = st.cat.target_mark or '@'
  if tokens[1] and tokens[1].text:sub(1, #mark) == mark then
    aimed = true
    local t, why = targets(st, game, tokens[1].text:sub(#mark + 1), req.sender)
    if not t then say(why); return out end
    who = t
    table.remove(tokens, 1)
  end
  if #tokens == 0 then return M.handle(st, { sender = req.sender, text = 'help' }, game) end

  local first = lower(tokens[1].text)
  local verb = st.verbs[first]
  if verb == 'help' then  -- one line per command, an example first
    local help = st.cat.messages and st.cat.messages.help
    say(type(help) == 'table' and help or M.msg(st, 'help'))
    return out
  end
  if verb == 'undo' then  -- the caller takes the thing out of the world and says so
    local mine = st.spawns[key] or {}
    out.undo = table.remove(mine)
    if not out.undo then say(M.msg(st, 'undo_none')) end
    return out
  end
  if verb == 'who' then
    local list = game.list('players')
    say(#list > 0 and rows(st, list, 'who_row') or M.msg(st, 'who_none'))
    return out
  end
  if verb == 'cheats' then
    local tags = game.list('tags')
    if tags == nil then say(M.msg(st, 'cheats_unknown')); return out end
    local on, prefix = {}, lower(st.cat.cheat_prefix or '')
    for _, t in ipairs(tags) do if lower(t.name):sub(1, #prefix) == prefix then on[#on + 1] = t end end
    say(#on > 0 and rows(st, on, 'cheats_row') or M.msg(st, 'cheats_none'))
    return out
  end
  if verb == 'ls' then
    local kind = tokens[2] and st.kinds[lower(tokens[2].text)]
    if not kind then
      local all = {}
      for name in pairs(st.cat.kinds or {}) do all[#all + 1] = name end
      table.sort(all)
      say(M.msg(st, 'ls_kinds', { kinds = table.concat(all, ' ') }))
      return out
    end
    local query = join(tokens, 3)
    local list = query == '' and (game.list(kind) or {}) or M.match(game.list(kind), query)
    say(#list > 0 and rows(st, list, 'ls_row') or M.msg(st, 'ls_none', { kind = kind, query = query }))
    return out
  end

  local query = join(tokens, verb == 'find' and 2 or 1)
  local command = st.commands[first]
  -- A lone word that is no verb, shortcut or game command means find.
  if not verb and not command and #tokens == 1 and not tokens[1].quoted then
    local cmds = game.list('commands') or {}
    if #cmds > 0 and #M.match(cmds, first) == 0 then verb = 'find' end
  end
  if verb == 'find' then
    local hits = {}
    for kind in pairs(st.cat.kinds or {}) do
      for _, e in ipairs(M.match(game.list(kind), query)) do
        hits[#hits + 1] = { name = e.name, id = e.id, kind = kind }
      end
    end
    table.sort(hits, function(a, b) return a.kind < b.kind or (a.kind == b.kind and a.name < b.name) end)
    local lines = {}
    for i, h in ipairs(hits) do
      if i > (st.cat.max_lines or 12) then
        lines[#lines + 1] = M.msg(st, 'more', { count = #hits - (st.cat.max_lines or 12) }); break
      end
      lines[#lines + 1] = M.msg(st, 'find_row', h)
    end
    say(#hits > 0 and lines or M.msg(st, 'find_none', { query = query }))
    return out
  end

  -- What to run: a shortcut's lines with its arguments resolved, or the typed line itself with any
  -- "quoted name" resolved to the game's id.
  local lines = {}
  if command then
    local c = st.cat.commands[command]
    local takes_name = false
    for _, a in ipairs(c.args or {}) do takes_name = takes_name or a.kind ~= nil end
    -- The player comes first, as on most game servers: give john titanium 10, heal all. A shortcut
    -- that takes a name only reads its first word as a player when more words follow it.
    local from, second = 2, tokens[2]
    if not aimed and second and not second.quoted and not second.text:match('^%-?%d') then
      local more = false
      for i = 3, #tokens do more = more or tokens[i].quoted or not tokens[i].text:match('^%-?%d+%.?%d*$') end
      if not takes_name then
        local t, why = targets(st, game, second.text, req.sender)
        if not t then say(why); return out end
        who, from = t, 3
      elseif more then
        local t = player_word(st, game, second.text, req.sender)
        if t then who, from = t, 3 end
      end
    end
    local values, words, numbers = {}, {}, {}
    for i = from, #tokens do  -- the name's words and the number can come in any order, quotes or not
      local t = tokens[i]
      if not t.quoted and t.text:match('^%-?%d+%.?%d*$') then numbers[#numbers + 1] = t.text
      else words[#words + 1] = t.text end
    end
    local name = table.concat(words, ' ')
    for _, a in ipairs(c.args or {}) do
      local typed
      if a.kind then
        typed, name = name ~= '' and name or nil, ''
      else
        typed = table.remove(numbers, 1)
      end
      if not typed and a.default == nil then
        say(M.msg(st, 'missing_arg', { command = command, arg = a.name, usage = usage(st, command) }))
        return out
      end
      if typed and a.kind then
        local id, why = resolve(st, game, a.kind, typed, req)
        if not id then say(why); return out end
        values[a.name] = id
      else
        values[a.name] = typed or a.default
      end
    end
    -- A command that takes its line from the game's own lists (console.json from_lists): the first of
    -- them that holds the item gives the line, with the count; none holding it is said, not sent.
    local listed
    if c.from_lists and game.list_line then
      for _, a in ipairs(c.args or {}) do
        if a.kind and values[a.name] then
          listed = game.list_line(values[a.name], values.count)
          if listed == false then say(M.msg(st, 'not_listed', { name = values[a.name] })); return out end
        end
      end
    end
    if listed then lines[1] = listed end
    for _, l in ipairs(not listed and c.lines or {}) do
      lines[#lines + 1] = (l:gsub('{(%w+)}', function(k) return values[k] or '' end))
    end
  else
    local words = {}
    for _, t in ipairs(tokens) do
      if t.quoted then
        local id = req.forced and req.forced[lower(t.text)]
        for _, kind in ipairs(not id and st.cat.resolve_kinds or {}) do
          local found = M.match(game.list(kind), t.text)
          if #found == 1 then id = found[1].id; break end
          if #found > 1 then
            local why
            id, why = choose(st, req, found, t.text)
            if not id then say(why); return out end
            break
          end
        end
        if not id then
          say(M.msg(st, 'no_match', { kind = table.concat(st.cat.resolve_kinds or {}, '/'), query = t.text }))
          return out
        end
        words[#words + 1] = id
      else
        words[#words + 1] = t.text
      end
    end
    lines[1] = table.concat(words, ' ')
  end

  for _, l in ipairs(lines) do
    local why = refused(st, l)
    if why then say(why); return out end
  end
  -- A world toggle (console.json world_toggles) sent for several players would switch on and off again
  -- with each of them: it runs once.
  for n, p in ipairs(who) do
    for _, l in ipairs(lines) do
      if n == 1 or not world_toggle(st, l) then out.runs[#out.runs + 1] = { player = p, line = l } end
    end
  end
  say(M.msg(st, 'ran', { count = #out.runs, players = table.concat(who, ', '), lines = table.concat(lines, ' | ') }))
  -- Only the run itself to report: the game's own result (the item arriving) says it.
  out.ran = #out.lines == 1
  return out
end

-- The line for item id from the game's own lists ({ { command = "Item {0} 1", ids = { [id] = true } }, ...},
-- in order): the first list that holds it, its {0} the item and its last number the count (when one
-- is given). false when lists were read and none holds it; nil when there are no lists to go by.
function M.list_line(lists, id, count)
  if not lists or #lists == 0 then return nil end
  for _, l in ipairs(lists) do
    if l.ids and l.ids[id] and tostring(l.command or ''):find('{0}', 1, true) then
      local line = l.command:gsub('{0}', function() return id end)
      if count then line = line:gsub('%s%d+%s*$', ' ' .. count) end
      return line
    end
  end
  return false
end

return M
