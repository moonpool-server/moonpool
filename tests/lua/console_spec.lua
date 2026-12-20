-- Tests for mod/MoonpoolHost/Scripts/console.lua with the shipped console.json and a fake game.
--   lua5.4 tests/lua/console_spec.lua   (from the repository root)
package.path = 'mod/MoonpoolHost/Scripts/?.lua;' .. package.path
local console = require('console')
local json = require('json')

local failures = 0
local function check(cond, what)
  if cond then print('ok ' .. what) else failures = failures + 1; print('not ok ' .. what) end
end

local f = assert(io.open('mod/MoonpoolHost/console.json', 'rb'))
local catalog = json.decode(f:read('a'))
f:close()

-- Every message key the code asks for exists in the catalog, so no reply is ever a bare key.
local missing = {}
for _, file in ipairs({ 'console.lua', 'recipe.lua' }) do
  local src = assert(io.open('mod/MoonpoolHost/Scripts/' .. file, 'rb')):read('a')
  for key in src:gmatch("msg%(%w+, '([%w_]+)'") do
    if not catalog.messages[key] then missing[#missing + 1] = file .. ':' .. key end
  end
end
check(#missing == 0,
  'every message key the code uses is in console.json (missing: ' .. table.concat(missing, ' ') .. ')')

-- On this build every cheat tag is the world's (the game logs "Adding global tag Cheat.GodMode" for
-- god); AddTag and RemoveTag change a tag on one player only, so no shortcut uses them.
local per_player = {}
for name, c in pairs(catalog.commands) do
  for _, line in ipairs(c.lines) do
    if line:match('^AddTag ') or line:match('^RemoveTag ') then per_player[#per_player + 1] = name end
  end
end
check(#per_player == 0,
  'no shortcut changes a world cheat with a per-player command (' .. table.concat(per_player, ' ') .. ')')
local off = table.concat(catalog.commands.normal.lines, '|')
for _, tag in ipairs(catalog.tags) do
  check(off:find('RemoveGlobalTag ' .. tag, 1, true) ~= nil, 'off removes ' .. tag)
end
-- FastBuild, God and the like are toggles that ignore a number: "FastBuild 0" turns fast build on.
check(not off:lower():find('fastbuild ', 1, true), 'off never toggles a cheat, it removes its tag')
check(catalog.cheat_per_sender >= 7, 'a macro of the game (seven lines at most) fits in the cheat queue')

local data = {
  items = { { id = 'DA_Titanium_ItemType', name = 'Titanium' },
            { id = 'DA_TitaniumIngot_ItemType', name = 'Titanium Ingot' },
            { id = 'DA_Copper_ItemType', name = 'Copper' },
            { id = 'DA_Raft_ItemType', name = 'Raft' } },
  places = { { id = 'Lifepod', name = 'Lifepod' } },
  players = { { id = 'a', name = 'dirtbikr59', eos = '0002', ping = 40 },
              { id = 'b', name = 'Johnny Pappis', eos = '0003', ping = 60 } },
  commands = { { id = 'Give', name = 'Give' }, { id = 'HealMe', name = 'HealMe' },
               { id = 'ClearSaves', name = 'ClearSaves' },
               { id = 'UnlockAllBioAbilities', name = 'UnlockAllBioAbilities' },
               { id = 'UnlockAllBiomodSlots', name = 'UnlockAllBiomodSlots' } },
  tags = { { id = 'Cheat.FreeBuild', name = 'Cheat.FreeBuild' }, { id = 'Other.Thing', name = 'Other.Thing' } },
}
local game = { host = 'SN2 Host', list = function(kind) return data[kind] end }
local me = { name = 'dirtbikr59', key = '0002' }
local function run(text, st) return console.handle(st or console.new(catalog), { sender = me, text = text }, game) end

-- Shortcuts with arguments: the fewest letters that name one item are enough.
local r = run('give tit 10')
check(#r.runs == 0 and r.lines[1]:find('Titanium Ingot', 1, true), 'g tit 10: two items start with tit, so it asks')
r = run('give "titanium ingot" 10')
check(r.runs[1] and r.runs[1].line == 'Give DA_TitaniumIngot_ItemType 10' and r.runs[1].player == 'dirtbikr59',
  'a quoted full name resolves')
r = run('give cop')
check(r.runs[1] and r.runs[1].line == 'Give DA_Copper_ItemType 1', 'a unique prefix resolves, and count defaults')
r = run('give')
check(#r.runs == 0 and r.lines[1]:find('item', 1, true), 'a missing argument is named')

-- Targets: me by default, a fuzzy player, everyone, the host.
r = run('@john heal')
check(#r.runs == 4 and r.runs[1].player == 'Johnny Pappis' and r.runs[1].line == 'HealMe',
  '@john h heals Johnny with every line')
r = run('@all HealMe')
check(#r.runs == 2, '@all runs for every player')
for _, toggle in ipairs({ 'UnlockAllBioAbilities', 'unlockallbiomodslots' }) do
  check(#run('@all ' .. toggle).runs == 1, 'a world toggle for everyone runs once, not once per player: ' .. toggle)
end
check(catalog.commands.heal.per_player == true and not catalog.commands.normal.per_player,
  'heal can be for another player; normal changes the world')
r = run('@zzz HealMe')
check(#r.runs == 0 and r.lines[1]:find('zzz', 1, true), 'an unknown player is refused by name')

-- The player first, as on most game servers: give john titanium 10, heal all.
r = run('give johnny copper 5')
check(r.runs[1] and r.runs[1].player == 'Johnny Pappis' and r.runs[1].line == 'Give DA_Copper_ItemType 5',
  'give PLAYER ITEM COUNT gives to that player')
r = run('give everyone copper')
check(#r.runs == 2, 'give everyone ITEM gives to every player')
r = run('give titanium ingot 2')
check(r.runs[1] and r.runs[1].player == 'dirtbikr59' and r.runs[1].line == 'Give DA_TitaniumIngot_ItemType 2',
  'a first word that starts no player name is part of the item')
r = run('give johnny 3')
check(#r.runs == 0 and r.lines[1]:find('johnny', 1, true), 'a lone word after give is the item, never the player')
r = run('heal johnny')
check(#r.runs == 4 and r.runs[1].player == 'Johnny Pappis', 'heal PLAYER heals that player')
r = run('heal all')
check(#r.runs == 8, 'heal all heals every player')
r = run('heal zzz')
check(#r.runs == 0 and r.lines[1]:find('zzz', 1, true), 'heal with an unknown player is refused, not run on you')
r = run('@john give dirt copper')
check(#r.runs == 0, 'with @ already naming the player, the next word is part of the item')
r = run('give')
check(r.lines[1] == 'use: give [player] <item> [count]', 'a missing argument shows how the shortcut is typed')

-- Anything else passes through as typed, with "quoted names" resolved.
r = run('SpawnSomething 3')
check(r.runs[1] and r.runs[1].line == 'SpawnSomething 3', 'an unknown line passes through untouched')
r = run('Give "copper" 5')
check(r.runs[1] and r.runs[1].line == 'Give DA_Copper_ItemType 5', 'a quoted name inside a raw line resolves')

-- The deny list holds, also through @all and in any case.
r = run('@all ClearSaves')
check(#r.runs == 0 and r.lines[1]:find('clearsaves', 1, true), 'a denied command never runs')
r = run('CrashServerNow')
check(#r.runs == 0, 'a prefix pattern in the deny list holds')

-- Discovery.
r = run('find tita')
check(#r.lines >= 2 and r.lines[1]:find('DA_Titanium', 1, true), 'find lists matches with their ids')
r = run('tita')
check(#r.runs == 0 and r.lines[1]:find('DA_Titanium', 1, true), 'a lone word that is no command means find')
r = run('list items cop')
check(r.lines[1]:find('DA_Copper_ItemType', 1, true), 'ls with a kind alias and a filter')
r = run('list')
check(r.lines[1]:find('items', 1, true), 'ls without a kind names the kinds')
r = run('who')
check(#r.lines == 2 and r.lines[2]:find('Johnny Pappis', 1, true), 'who lists players with eos and ping')
r = run('cheats')
check(#r.lines == 1 and r.lines[1] == 'Cheat.FreeBuild', 'cheats lists only the cheat tags')
r = console.handle(console.new(catalog), { sender = me, text = 'cheats' }, { list = function() return nil end })
check(r.lines[1] == catalog.messages.cheats_unknown, 'cheats says so when the tags cannot be read')

-- No shortcuts: a short form is not a command (it goes to the game as typed), and nothing repeats.
local st = console.new(catalog)
r = run('g cop', st)
check(r.runs[1] and r.runs[1].line == 'g cop', 'g is not give: the line goes to the game as typed')
r = run('.', st)
check(r.runs[1] == nil or r.runs[1].line == '.', 'a dot repeats nothing')

-- Forgiving input: a number answers a question, words and the number in any order, no quotes needed.
st = console.new(catalog)
r = run('give tit 10', st)
check(#r.runs == 0 and r.lines[1]:find('1 Titanium  2 Titanium Ingot', 1, true), 'an unclear name asks with numbers')
r = run('2', st)
check(r.runs[1] and r.runs[1].line == 'Give DA_TitaniumIngot_ItemType 10', 'a bare number picks, and the line runs')
r = run('2', st)
check(#r.runs == 0 and not r.lines[1]:find('Ingot', 1, true), 'with no question waiting, a number picks nothing')
run('give tit', st)
r = run('9', st)
check(#r.runs == 0 and r.lines[1]:find('1 to 2', 1, true), 'a number past the choices says the range')
r = run('give 10 titanium ingot')
check(r.runs[1] and r.runs[1].line == 'Give DA_TitaniumIngot_ItemType 10', 'the number first, the name unquoted')
r = run('heal')
check(#r.runs == #catalog.commands.heal.lines and r.runs[1].line == catalog.commands.heal.lines[1],
  'a command with several lines runs each of them')
local first = json.decode(json.encode(catalog)); first.on_ambiguous = 'first'
r = console.handle(console.new(first), { sender = me, text = 'give tit' }, game)
check(r.runs[1] and r.runs[1].line == 'Give DA_Titanium_ItemType 1', 'on_ambiguous first takes the best match')

-- Help.
r = run('')
check(#r.runs == 0 and r.lines[1]:find('give', 1, true), 'an empty line shows help')

-- A message relayed between players' games: a cheat channel passes only from an admin, never a denied command.
local execute = catalog.cheat_channel .. '.Execute'
check(console.relay(st, 'GameplayMessage.HUDMessage.String', '(String="hello")', false) == true,
  'a message on another channel passes from anyone')
check(console.relay(st, execute, '(String="GetCoords")', true) == true, 'an admin may send a command to every game')
local pass, why = console.relay(st, execute, '(String="GetCoords")', false)
check(pass == false and why == 'not an admin', 'a player who is not an admin may not')
pass, why = console.relay(st, execute, '(String="CrashServer")', true)
check(pass == false and why:find('crashserver', 1, true) ~= nil, 'an admin may not send a denied command to every game')

-- Commands that carry other commands are refused whole: the deny list reads only the first word.
r = run('ExecuteForAll ClearSaves')
check(#r.runs == 0, 'a command that would run another on every game is refused')
r = run('RunMacro Anything')
check(#r.runs == 0, 'a macro started on the host, whose lines nobody checks, is refused')

-- Undo: a spawn line that names an item with a world class is remembered per player, newest last.
local u = console.new(catalog)
game.class_of = function(name) return ({ da_raft_itemtype = 'BP_Raft_C' })[name:lower()] end
check(console.spawned(u, 'k', 'Give DA_Raft_ItemType 1', game) == nil, 'a line that is not a spawn is not remembered')
check(console.spawned(u, 'k', 'Spawn DA_Copper_ItemType', game) == nil,
  'an item that puts nothing in the world is not remembered')
local got = console.spawned(u, 'k', 'spawn DA_Raft_ItemType 1', game)
check(got and got.class == 'BP_Raft_C' and got.name == 'DA_Raft_ItemType',
  'a spawn is remembered with the class its item puts in the world')
check(console.spawned(u, 'k', 'Spawn DA_RAFT_ItemType', game) ~= nil, 'whatever the case of the name')
r = console.handle(u, { sender = { name = 'dir', key = 'k' }, text = 'undo' }, game)
check(r.undo and r.undo.class == 'BP_Raft_C' and #r.runs == 0,
  'undo hands back the newest spawn and runs nothing itself')
console.handle(u, { sender = { name = 'dir', key = 'k' }, text = 'undo' }, game)
r = console.handle(u, { sender = { name = 'dir', key = 'k' }, text = 'undo' }, game)
check(not r.undo and r.lines[1] == catalog.messages.undo_none, 'with nothing left, undo says so')
r = console.handle(u, { sender = { name = 'other', key = 'o' }, text = 'undo' }, game)
check(not r.undo, 'one player cannot undo the spawn of another')

-- A line from the game's own screens runs as it is, for its sender; the deny list still holds.
r = console.exact(st, { sender = { name = 'dir', key = 'k' }, text = 'Item DA_TestItem 2' })
check(#r.runs == 1 and r.runs[1].line == 'Item DA_TestItem 2' and r.runs[1].player == 'dir',
  'an exact line is not looked up')
r = console.forwarded(st, { sender = me, text = 'Give DA_Copper_ItemType 5' }, game)
check(r.runs[1] and r.runs[1].line == 'Give DA_Copper_ItemType 5', 'a forwarded line naming an exact id runs as it is')
r = console.forwarded(st, { sender = me, text = 'Give 10 copper' }, game)
check(r.runs[1] and r.runs[1].line == 'Give DA_Copper_ItemType 10', 'a typed give in the game console is looked up')
r = console.forwarded(st, { sender = me, text = '!heal johnny' }, game)
check(#r.runs == 4 and r.runs[1].player == 'Johnny Pappis', 'a typed !heal PLAYER in the game console works')
r = console.forwarded(st, { sender = me, text = catalog.signal_word .. ' !give 10 copper' }, game)
check(r.runs[1] and r.runs[1].line == 'Give DA_Copper_ItemType 10', 'a ! after the console word is dropped')
r = console.forwarded(st, { sender = me, text = 'GetCoords 3' }, game)
check(r.runs[1] and r.runs[1].line == 'GetCoords 3', 'a game command that is no shortcut runs as typed')
r = console.forwarded(st, { sender = me, text = catalog.signal_word .. ' Give "copper" 5' }, game)
check(r.runs[1] and r.runs[1].line == 'Give DA_Copper_ItemType 5',
  'a forwarded line with the console word is a console line')
r = console.exact(st, { sender = { name = 'dir', key = 'k' }, text = 'CrashServer' })
check(#r.runs == 0 and #r.lines == 1, 'an exact line on the deny list never runs')

-- One command per line on every path: the engine's console runs each part of a line split at | or a
-- line break, so a second command after a harmless first word would pass the deny list.
local chained = { 'GetCoords | CrashServer', 'GetCoords|ClearSaves', 'GetCoords\nCrashServer',
  'GetCoords\rCrashServer', 'GetCoords; CrashServer', 'GetCoords `CrashServer' }
-- A console line is split into words, so a line break there only separates words; whatever runs
-- from it must still be one command.
local function one_each(runs)
  for _, run_ in ipairs(runs) do if run_.line:find('[%c;|`]') then return false end end
  return true
end
for _, line in ipairs(chained) do
  local shown = line:gsub('%c', '\\n')
  r = console.exact(st, { sender = me, text = line })
  check(#r.runs == 0 and r.lines[1] == catalog.messages.chained, 'exact refuses a chained line: ' .. shown)
  r = run(line)
  check(one_each(r.runs), 'handle never runs a chained line: ' .. shown)
  r = console.forwarded(st, { sender = me, text = line }, game)
  check(#r.runs == 0, 'a forwarded game line that is chained never runs: ' .. shown)
  r = console.forwarded(st, { sender = me, text = catalog.signal_word .. ' ' .. line }, game)
  check(one_each(r.runs), 'a forwarded console line never runs chained: ' .. shown)
  pass = console.relay(st, execute, '(String="' .. line .. '")', true)
  check(pass == false, 'relay refuses a chained command: ' .. shown)
end
pass = console.relay(st, execute, '(String="GetCoords") | (String="CrashServer")', true)
check(pass == false, 'relay checks the whole message, not only the part the pattern reads')
r = run('Give "titanium ingot" 2')
check(r.runs[1] and r.runs[1].line == 'Give DA_TitaniumIngot_ItemType 2', 'a name with spaces still runs')
r = console.exact(st, { sender = me, text = 'Item DA_TestItem 2' })
check(#r.runs == 1, 'an exact line with spaces still runs')

-- The host's own console.json: objects merge, lists replace, an empty deny list included.
local shipped = json.decode(json.encode(catalog))
local own = '{"deny": [], "commands": {"full": {"aliases": ["full"], "lines": ["HealMe"]}}}'
local merged = console.merge(shipped, json.decode(own))
check(#merged.deny == 0 and #catalog.deny > 0, 'an empty deny list in the host file clears the shipped one')
check(merged.commands.full and merged.commands.give ~= nil, 'a host command is added beside the shipped ones')
merged = console.merge(json.decode(json.encode(catalog)), json.decode('{"deny": ["Foo"]}'))
check(#merged.deny == 1 and merged.deny[1] == 'Foo', 'a host deny list replaces the shipped one')

local function typed(text) return console.forwarded(console.new(catalog), { sender = me, text = text }, game) end
local wipes = { 'DestroyAll Actor', 'DestroyAllActorsOfClass X', 'DestroyAllPawnsExceptTarget', 'DestroyPawns' }
for _, line in ipairs(wipes) do
  check(#run(line).runs == 0 and #typed(line).runs == 0, 'a cheat that wipes the world is refused: ' .. line)
end
check(#typed('DestroyTarget').runs == 1, 'removing the one thing an admin looks at is allowed')
local ran = run('give johnny copper 5')
check(ran.ran == true and #ran.runs == 1, 'a line that only ran says so, so the host can skip the card')
check(not run('who').ran and not run('give').ran, 'an answer or a usage reply is not a plain run')

local help = run('help')
check(#help.lines >= 8 and help.lines[1]:find('give john titanium 10', 1, true),
  'help is one line per command, each with an example')
for _, line in ipairs(help.lines) do
  check(not line:find('[<|]'), 'help shows examples, not syntax notation: ' .. line)
end

-- give takes its line from the game's own lists: the Item list gives, the Spawn list spawns.
local lists = { { command = 'Item {0} 1', ids = { DA_Copper_ItemType = true } },
  { command = 'Spawn {0} 1', ids = { DA_Copper_ItemType = true, DA_Raft_ItemType = true } } }
check(console.list_line(lists, 'DA_Copper_ItemType', 5) == 'Item DA_Copper_ItemType 5',
  'the Item list first, with the count')
check(console.list_line(lists, 'DA_Raft_ItemType', '1') == 'Spawn DA_Raft_ItemType 1',
  'only in the Spawn list: spawned')
check(console.list_line(lists, 'DA_Titanium_ItemType') == false, 'in neither list: false')
check(console.list_line({}, 'DA_Copper_ItemType') == nil and console.list_line(nil, 'x') == nil, 'no lists: nil')
check(console.list_line({ { command = 'Item {0} 1', ids = { ['A%1'] = true } } }, 'A%1', 2) == 'Item A%1 2',
  'an id with % is put in as written')
local listed = { host = 'SN2 Host', list = game.list,
  list_line = function(id, count) return console.list_line(lists, id, count) end }
local function run_listed(text) return console.handle(console.new(catalog), { sender = me, text = text }, listed) end
r = run_listed('give raft')
check(r.runs[1] and r.runs[1].line == 'Spawn DA_Raft_ItemType 1',
  'give raft: the game only spawns it, so it is spawned')
r = run_listed('give copper 3')
check(r.runs[1] and r.runs[1].line == 'Item DA_Copper_ItemType 3', 'give copper 3: the Item list gives it')
r = run_listed('give titanium')
check(#r.runs == 0 and r.lines[1]:find('neither', 1, true), 'an item in neither list is not sent, and that is said')
r = run_listed('give johnny raft')
check(r.runs[1] and r.runs[1].player == 'Johnny Pappis' and r.runs[1].line == 'Spawn DA_Raft_ItemType 1',
  'for another player, the same')

if failures > 0 then os.exit(1) end
print('console: ok')
