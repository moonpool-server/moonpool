-- Tests for client-mods/MoonpoolConsole/Scripts/catalog.lua: the palette's entries and search.
--   lua5.4 tests/lua/console_catalog_spec.lua   (from the repository root)
local cat = dofile('client-mods/MoonpoolConsole/Scripts/catalog.lua')

local failures = 0
local function check(cond, what)
  if cond then print('ok ' .. what) else failures = failures + 1; print('not ok ' .. what) end
end
local function names(list) local o = {}; for i, e in ipairs(list) do o[i] = e.name end; return table.concat(o, ',') end

local actions = { { label = 'Give', line = 'Item {id} {count}' }, { label = 'Spawn', line = 'Spawn {id} {count}' },
  { label = 'Equip', line = 'Equip {id}', equippable = true } }
local items = cat.items({
  DA_AirBladder_ItemType = { label = 'Air Bladder', category = 'Equipment', published = true, equippable = true },
  DA_Algae_A = { label = 'Algae Block', category = 'Resource', published = true },
  DA_Algae_B = { label = 'Algae Block', category = 'Resource', published = true },
  DA_Secret = { label = 'Secret Thing', category = 'Tools', published = false },
  DA_Blank = { label = '', category = 'Tools', published = true },
}, actions, false)
check(#items == 3, 'unpublished items and items with no name are left out')
check(#cat.items({ DA_A = { label = 'A', category = '', published = true },
  DA_B = { label = 'B', category = '', published = true } },
  { { label = 'Give', line = 'Item {id} {count}', ids = { DA_A = true } } }, false) == 1,
  'an item none of the game lists holds, so with no action, is left out')
local found = cat.search(items, 'air')
check(#found == 1 and found[1].name == 'Air Bladder', 'one row per item: "air" finds Air Bladder once')
check(#found[1].actions == 3, 'an equippable item offers Give, Spawn and Equip')
local algae = cat.search(items, 'algae')
check(#algae == 2 and algae[1].detail ~= algae[2].detail, 'same-named items are told apart by their data id')
check(#algae[1].actions == 2, 'an item the game does not call equippable offers no Equip')
check(#cat.items({ DA_Secret = { label = 'Secret', category = '', published = false } }, actions, true) == 1,
  'show_unpublished shows them')

check(cat.line(found[1], found[1].actions[1], {}) == 'Item DA_AirBladder_ItemType 1',
  'an action fills in the id and the default count')
check(cat.line(found[1], found[1].actions[1], { count = 5 }) == 'Item DA_AirBladder_ItemType 5',
  'a given count is used')
check(cat.line(found[1], found[1].actions[3], { count = 5 }) == 'Equip DA_AirBladder_ItemType',
  'an action without a count sends none')

local host = cat.host_commands({ word = 'mp',
  commands = { give = { aliases = { 'give' },
    args = { { name = 'item', kind = 'items' }, { name = 'count', default = '1' } } },
               heal = { aliases = { 'heal' } } },
  verbs = { who = { 'who' }, ls = { 'list' } },
  help = { 'give titanium 10 · give john titanium 10: items', 'heal · heal john: to full', 'who: who is on',
           'list items cop · list commands: browse one kind' } })
local give = cat.search(host, 'give')[1]
check(give and give.detail == 'give titanium 10 · give john titanium 10: items', 'a server command shows its help line')
local line, missing = cat.line(give, give.actions[1], {})
check(line == nil and missing == 'item', 'a server command with an argument nobody gave says which')
check(cat.line(give, give.actions[1], { item = 'titanium' }) == 'mp give titanium 1',
  'a server command is led by its word')
local ls = cat.search(host, 'list')[1]
check(ls and ls.name == 'list' and ls.detail:find('^list items'), 'a verb is named by its first alias')
check(#cat.host_commands(nil) == 0 and #cat.host_commands({}) == 0, 'no server table, no server commands')

local game = cat.game_commands({ healme = 'HealMe', heal = 'Heal', healtarget = 'HealTarget' }, 'game')
local heal = cat.search(game, 'heal')
check(names(heal) == 'Heal,HealMe,HealTarget', 'a name that starts with the query comes first, shorter first')
do
  local same = { { key = 'g', name = 'Heal', kind = 'game', detail = '' },
    { key = 'm', name = 'heal', kind = 'mine', detail = '' },
    { key = 's', name = 'heal', kind = 'server', detail = '' } }
  check(cat.search(same, 'heal')[1].key == 's', "the server's command comes before a game one of the same name")
end
check(names(cat.search(game, 'target')) == 'HealTarget', 'a word anywhere still matches')
local mixed = { { key = 'a', name = 'Repair Tool', detail = '', kind = 'item' },
                { key = 'b', name = 'Unrepaired', detail = '', kind = 'item' },
                { key = 'c', name = 'Tool Repair', detail = '', kind = 'item' } }
check(names(cat.search(mixed, 'repair')) == 'Repair Tool,Tool Repair,Unrepaired',
  'name start, then a word start, then anywhere')
check(names(cat.search(mixed, '', nil, nil, { c = true })) == 'Tool Repair,Unrepaired,Repair Tool',
  'pinned first when nothing is typed')
local top, all = cat.search(mixed, '', 2)
check(#top == 2 and all == 3, 'limit cuts the rows but the count says how many matched')
check(#cat.search(mixed, 'repair', nil, 'command') == 0, 'a kind limits the search to it')
check(names(cat.search(mixed, 'r.p')) == '', 'a query is matched as text, not as a pattern')
do
  local metals = { { key = 't', name = 'Titanium', detail = 'Resource', kind = 'item' },
    { key = 'i', name = 'Titanium Ingot', detail = 'Resource', kind = 'item' },
    { key = 'g', name = 'Glass', detail = 'Resource', kind = 'item' } }
  local list, count, nearly = cat.search(metals, 'titanum')
  check(names(list) == 'Titanium,Titanium Ingot' and count == 2 and nearly == true,
    'a word one letter short finds the rows it nearly names, and says they are near')
  check(names(cat.search(metals, 'tiatnium')) == 'Titanium,Titanium Ingot', 'two letters swapped still finds it')
  check(names(cat.search(metals, 'titaniumm ingot')) == 'Titanium Ingot', 'the other words still have to be there')
  check(names(cat.search(metals, 'glxss')) == 'Glass', 'one wrong letter still finds it')
  check(names(cat.search(metals, 'gxxss')) == '', 'two wrong letters find nothing')
  check(names(cat.search(metals, 'gls')) == '', 'a word under four letters has to be exact')
  check(names(cat.search(metals, 'kitanium')) == '', 'the first letter has to be right')
  list, count, nearly = cat.search(metals, 'titan')
  check(#list == 2 and count == 2 and nearly == false, 'rows that have the word are not called near')
  check(select(3, cat.search(metals, 'zzzz')) == false, 'nothing found is not called near')
end

local own = cat.own({ { name = 'Day', line = 'DayOnly 1' }, { name = 'bad' }, 'junk' })
check(#own == 1 and cat.line(own[1], own[1].actions[1]) == 'DayOnly 1',
  "a player's own entry runs its line; bad ones are skipped")

local old = cat.items({ DA_Old = { label = 'Old Sponge', category = 'Deprecated', published = true } }, actions, false,
  { 'Deprecated' })
check(#old == 0, "an item in a folder the game keeps for old things is hidden")
local rules = { { '^Spawn ', '{word} undo' }, { '^mp tag (%S+)$', 'mp untag %1' },
  { '^DayOnly 1$', 'DayOnly 0' }, { '^(God)$', '%1' } }
check(cat.opposite('Spawn DA_Seamoth 1', rules, 'adm') == 'adm undo', 'a spawn is undone by the server')
check(cat.opposite('mp tag Cheat.Fly', rules) == 'mp untag Cheat.Fly', 'a capture is carried into the undo')
check(cat.opposite('DayOnly 1', rules) == 'DayOnly 0' and cat.opposite('God', rules) == 'God',
  'a setting is set back; a toggle is pressed again')
check(cat.opposite('Item DA_Glass 10', rules) == nil, 'nothing is offered where nothing undoes it')
do
  local crew = { { label = 'Me' }, { label = 'Jane', who = 'Jane' }, { label = 'Jane Doe', who = 'Jane Doe' },
    { label = 'Sam Reed', who = 'Sam Reed' }, { label = 'Samuel', who = 'Samuel' },
    { label = 'Everyone', who = 'all' } }
  check(cat.first_word_clear(crew, 1) and cat.first_word_clear(crew, 2),
    'the player, and a whole name of one word, are clear to the server')
  check(not cat.first_word_clear(crew, 3), "a first word that is someone else's whole name is not")
  check(not cat.first_word_clear(crew, 4), "nor one that someone else's name starts with")
  check(cat.first_word_clear(crew, 5), 'a longer name that starts with another first word is clear')
end
local tag_lines = dofile('client-mods/MoonpoolConsole/Scripts/config.lua').tag_lines
check(cat.tag_of('ToggleGlobalTag Cheat.Fly', tag_lines) == 'Cheat.Fly'
  and cat.tag_of('RemoveGlobalTag Cheat.Fly', tag_lines) == 'Cheat.Fly',
  'the tag is read out of a line that sets one')
check(cat.tag_of('God', tag_lines) == nil and cat.tag_of('ToggleGlobalTag', tag_lines) == nil
  and cat.tag_of('mp tag Cheat.Fly', tag_lines) == nil,
  "and no other line has one (a server's tag is the server's)")
local mac = cat.macros({ { name = 'QuickNav', detail = 'fast travel' } })
check(#mac == 1 and mac[1].kind == 'macro' and cat.line(mac[1], mac[1].actions[1]) == 'RunMacro QuickNav'
  and mac[1].actions[1].local_run, 'a macro runs through the game on this PC')

local mine = cat.own({ { name = 'Night shift', detail = 'dark, frozen', args = { { name = 'hour', default = '22' } },
  actions = { { label = 'Start', line = 'SetTimeOfDay {hour}' }, { label = 'Stop', line = 'UnfreezeTime' } } },
  { name = 'Local', line = 'stat fps', local_run = true }, { name = 'No actions', actions = { 'junk' } } })
check(#mine == 2, 'own rows with several actions or one line are kept; one with no usable action is skipped')
check(cat.line(mine[1], mine[1].actions[1], {}) == 'SetTimeOfDay 22' and mine[1].actions[2].label == 'Stop',
  'an own row fills its own arguments and offers each of its actions')
check(mine[2].actions[1].local_run and not mine[1].actions[1].local_run, 'only a row that says so runs on this PC')

check(cat.draft(found[1], found[1].actions[1], {}) == 'Item DA_AirBladder_ItemType 1',
  'the line to edit is the whole line an item action would send')
check(cat.draft(give, give.actions[1], {}) == 'mp give ', 'a server command is drafted up to the argument still needed')

check(cat.list_line('Item {0} 1') == 'Item {id} {count}' and cat.list_line('Equip {0}') == 'Equip {id}',
  "a game list's command becomes the action's line, its number the count")
check(cat.list_line('Summon') == nil, 'a command that names no item gives no action')
local acts = cat.list_actions({ { label = 'Give', command = 'Item {0} 1', ids = { DA_Ti = true } },
  { label = 'Spawn', command = 'Spawn {0} 1', ids = { DA_Ti = true, DA_Tadpole = true } },
  { label = 'Equip', command = 'Equip {0}', ids = {} } })
check(#acts == 2, 'a list that could not be read is left out')
local placed = cat.items({ DA_Tadpole = { label = 'Tadpole', category = '', published = true },
  DA_Ti = { label = 'Titanium', category = 'Resource', published = true } }, acts)
local by = {}
for _, e in ipairs(placed) do by[e.name] = e end
check(#by.Tadpole.actions == 1 and by.Tadpole.actions[1].label == 'Spawn' and #by.Titanium.actions == 2,
  "each item gets only the actions whose game list holds it: Tadpole spawns, Titanium gives and spawns")
check(cat.line(by.Titanium, by.Titanium.actions[1], { count = 5 }) == 'Item DA_Ti 5',
  "the game's own command, with the count")
check(cat.list_actions({ { label = 'Give', command = 'Item {0} 1', ids = {} } }) == nil,
  'no list read: nil, so the caller keeps its own actions')

check(give.signature == 'mp give  <item: items>  [count = 1]',
  'a server command shows its arguments, a default in brackets')
local sig = cat.game_commands({ give = 'Give' }, '', { Give = { { name = 'ItemName', kind = 'text' },
  { name = 'Amount', kind = 'number' } } })[1].signature
check(sig == 'Give  <ItemName: text>  <Amount: number>', "a game command shows its parameters and their kinds")

local shown = cat.items({ DA_A = { label = 'Algae Block', category = 'Resource', published = true },
  DA_B = { label = 'Algae Block', category = 'Resource', published = true },
  DA_C = { label = 'Copper', category = 'Resource', published = true } }, actions)
local det = {}
for _, e in ipairs(shown) do det[e.id] = e.detail end
check(det.DA_C == 'Resource', "an item's second line is its category in the game's data")
check(det.DA_A == 'Resource · DA_A' and det.DA_B == 'Resource · DA_B', 'the data name is added where names are shared')
local mixed2 = { { kind = 'recent', name = 'give glass' }, { kind = 'item', name = 'Glass' } }
check(#cat.searchable(mixed2, nil, 'gla') == 1 and #cat.searchable(mixed2, nil, '') == 2
  and #cat.searchable(mixed2, 'recent', 'gla') == 2, 'recent lines show on their tab, or on All with nothing typed')
check(cat.for_others('{word} @{who} {line}', 'mp', 'Johnny Pappis', 'Spawn DA_CopperWire_ItemType 1')
  == 'mp @Johnny Spawn DA_CopperWire_ItemType 1', "for someone else, the chosen action's own line, as that player")
check(cat.for_others('{word} @{who} {line}', 'mp', 'all', 'Equip DA_X') == 'mp @all Equip DA_X',
  'everyone, by the server word')

local for_all = cat.host_commands({ word = 'mp', commands = { heal = { aliases = { 'heal' }, per_player = true },
  normal = { aliases = { 'normal' } } } })
for _, e in ipairs(for_all) do
  check(e.per_player == (e.name == 'heal'), 'only a per-player command offers other players: ' .. e.name)
  if e.name == 'heal' then
    check(cat.for_others('{word} @{who} {line}', 'mp', 'Johnny Pappis', cat.line(e, e.actions[1]))
      == 'mp @Johnny heal', "a server command for someone else carries the server's word once")
  end
end

local twice, last = cat.double_click(nil, 'a', 10, 0.6)
check(not twice and last.key == 'a', 'one click sends nothing')
check(cat.double_click(last, 'a', 10.4, 0.6) == true, 'a second click on the same row sends')
check(cat.double_click(last, 'b', 10.4, 0.6) == false, 'a click on another row does not')
check(cat.double_click(last, 'a', 11, 0.6) == false, 'nor a slow second click')

-- What Enter does: the one answer the palette shows and sends.
do
  local trap = { key = 'item:DA_FlyTrap', id = 'DA_FlyTrap', name = 'Fly Trap', kind = 'item', detail = 'Flora',
    actions = { { label = 'Give', line = 'Item {id} {count}' } }, args = { { name = 'count', default = '1' } } }
  local day = { key = 'game:DayOnly', name = 'DayOnly', kind = 'command', detail = '',
    actions = { { label = 'Run', line = 'DayOnly' } }, args = {} }
  local who = { key = 'host:who', name = 'who', kind = 'server', detail = 'give · who · heal',
    actions = { { label = 'Run', line = 'mp who' } }, args = {} }
  local give_row = { key = 'host:give', name = 'give', kind = 'server', detail = '',
    actions = { { label = 'Run', line = 'mp give {item} {count}' } },
    args = { { name = 'item' }, { name = 'count', default = '1' } } }
  local macro = cat.macros({ { name = 'Superman', id = 'Superman' } }, 'RunMacro {id}')[1]
  local function pending(text, entry, more)
    local wanted, n = text:match('^(.-)%s+(%d+)$')
    local s = { text = text, search = wanted or text, count = tonumber(n), entry = entry,
      action = entry and entry.actions[1], game = { fly = 'Fly', dayonly = 'DayOnly' }, word = 'mp',
      host = { commands = { give = {} }, verbs = {} }, everyone = 'all', for_others = '{word} @{who} {line}',
      typed = function(l)
        if l:match('^%s*$') then return nil end
        return { line = l:match('^mp ') and l or 'typed:' .. l }
      end }
    for k, v in pairs(more or {}) do s[k] = v end
    return cat.pending(s)
  end
  local p = pending('fly trap', trap)
  check(p.line == 'Item DA_FlyTrap 1' and not p.typed,
    'a row named by every word typed goes, though its first word is a command')
  check(pending('fly trap 3', trap).line == 'Item DA_FlyTrap 3', 'and takes the count typed')
  p = pending('DayOnly 1', day)
  check(p.line == 'typed:DayOnly 1' and p.typed and p.keep == 'DayOnly 1',
    'a command typed with what it needs goes as typed')
  check(pending('give john trap', trap).line == 'typed:give john trap',
    'so does one whose words the chosen row does not all have')
  check(pending('give john trap', trap, { clicked = true }).line == 'Item DA_FlyTrap 1',
    'a double clicked row goes whatever is typed')
  check(pending('dayonly', day).line == 'DayOnly', 'a command alone sends its row')
  check(pending('zzz', nil).line == 'typed:zzz', 'with no row the typed line goes')
  check(pending('', nil) == nil and pending('  ', nil) == nil, 'with no row and nothing typed, nothing goes')
  p = pending('who', who)
  check(p.line == 'mp who' and p.keep == 'mp who', "a server row goes to the server's console")
  p = pending('give', give_row)
  check(p.missing == 'item' and p.draft == 'mp give ' and p.line == nil,
    'an action that needs more sends nothing and says what')
  p = pending('trap', trap, { who = 'Johnny Pappis' })
  check(p.line == 'mp @Johnny Item DA_FlyTrap 1' and not p.confirm, 'an item for another player is run as them')
  p = pending('trap', trap, { who = 'all' })
  check(p.line == 'mp @all Item DA_FlyTrap 1' and p.confirm == true, 'one for everyone waits to be confirmed')
  check(pending('who', who, { who = 'all' }).line == 'mp who', 'a row that is for nobody else ignores who is chosen')
  p = pending('super', macro)
  check(p.line == 'RunMacro Superman' and p.here == true, 'a macro runs on this PC')
  check(pending('trap', { name = 'Fly Trap', kind = 'item', actions = {} }) == nil,
    'a row with no action sends nothing')
end

check(cat.nth_shown({ false, false, true, false, false, true, false }, 7, 3) == 4,
  'Alt and 3 shows the third tab on screen')
check(cat.nth_shown({}, 7, 7) == 7 and cat.nth_shown({ [3] = true }, 7, 7) == nil,
  'and nothing past the last one')

local go, waiting = cat.confirm(nil, 'mp @all Item DA_X 1', 100, 5)
check(not go and waiting.line == 'mp @all Item DA_X 1', 'a line for everyone waits on the first Enter')
go, waiting = cat.confirm(waiting, 'mp @all Item DA_X 1', 103, 5)
check(go and waiting == nil, 'the same line within the window goes')
go = cat.confirm({ line = 'mp @all Item DA_X 1', at = 100 }, 'mp @all Item DA_X 1', 106, 5)
check(not go, 'a second Enter after the window waits again')
go = cat.confirm({ line = 'mp @all Item DA_X 1', at = 100 }, 'mp @all Item DA_Y 1', 101, 5)
check(not go, 'a different line waits again')

-- stage: one step per frame, steps added on the way run too, done comes last
do
  local frames, ran, finished = {}, {}, false
  local function later(fn) frames[#frames + 1] = fn end
  local queue = {}
  queue[1] = function() ran[#ran + 1] = 'a'; queue[#queue + 1] = function() ran[#ran + 1] = 'c' end end
  queue[2] = function() ran[#ran + 1] = 'b' end
  cat.stage(queue, later, function() finished = true end)
  check(#ran == 0, 'stage runs nothing until a later frame')
  local per_frame = {}
  while #frames > 0 do
    local fn = table.remove(frames, 1)
    local before = #ran
    fn()
    per_frame[#per_frame + 1] = #ran - before
  end
  check(table.concat(ran) == 'abc', 'stage runs the steps in order, including one added by a step')
  local most = 0
  for _, n in ipairs(per_frame) do most = math.max(most, n) end
  check(most == 1, 'stage runs at most one step per frame')
  check(finished, 'stage calls done after the last step')
end

do
  local slomo = cat.game_commands({ slomo = 'Slomo' }, '', { Slomo = { { name = 'Rate', kind = 'number' } } })[1]
  local to_give = cat.host_commands({ word = 'mp', commands = { give = { aliases = { 'give' },
    args = { { name = 'who' }, { name = 'item' }, { name = 'count', default = '1' } } } } })[1]
  local known = { slomo = slomo, give = to_give }
  local function typing(text) return cat.typing(text, 'mp', known, '[ {param} ]') end
  check(typing('slomo') == nil, 'no signature while the command name is still being typed')
  check(typing('slomo ') == 'Slomo  [ <Rate: number> ]', 'after the name and a space the first parameter is marked')
  check(typing('SLOMO 0.5') == 'Slomo  [ <Rate: number> ]', 'and while its value is typed')
  check(typing('slomo 0.5 ') == 'Slomo  <Rate: number>', 'past the last parameter none is marked')
  check(typing('give john gl') == 'mp give  <who>  [ <item> ]  [count = 1]', "a server command's second parameter")
  check(typing('mp give john glass ') == 'mp give  <who>  <item>  [ [count = 1] ]', "led by the server's word too")
  check(typing('glass 10') == nil, 'a line that begins with no command has no signature')
  check(typing('mp ') == nil and typing('') == nil, "the server's word alone names no command")
end

do
  local order = cat.search({ { key = 'a', name = 'Aaa', detail = '' }, { key = 'b', name = 'B', detail = '' },
    { key = 'c', name = 'Cc', detail = '' } }, '', nil, nil, { c = 1, a = 2 })
  check(names(order) == 'Cc,Aaa,B', 'rows put first keep the order they were given')
end

do
  local players = { { label = 'Me' }, { label = 'John Smith', who = 'John Smith' }, { label = 'Joan', who = 'Joan' },
    { label = 'Zed', who = 'Zed' }, { label = 'Everyone', who = 'all' } }
  check(cat.target_named(players, 'z') == 4, 'the start of a name picks that player')
  check(cat.target_named(players, 'JOAN') == 3, 'whatever the case')
  local i, several = cat.target_named(players, 'jo')
  check(i == nil and several == 2, 'a start two players share picks neither, and says there are two')
  i, several = cat.target_named(players, 'bob')
  check(i == nil and several == 0, 'a name no player has picks no one')
  check(cat.target_named(players, 'all') == 5 and cat.target_named(players, 'every') == 5,
    "everyone goes by its own label and by the server's word")
  check(cat.target_named({ { label = 'Jo', who = 'Jo' }, { label = 'John', who = 'John' } }, 'jo') == 1,
    'a whole name wins over a name that only starts with it')
  check(cat.pending({ text = 'gold @bob', search = 'gold', nobody = 'no such player', entry = { name = 'Gold' },
    action = { line = 'Item gold 1' } }).nobody == 'no such player', 'with a name no one has, nothing is sent')
  local function slots(chosen, max)
    local o = {}
    for n, s in ipairs(cat.target_slots(players, chosen, max, '+{count}')) do
      o[n] = s.label .. ':' .. tostring(s.index)
    end
    return table.concat(o, ' ')
  end
  check(slots(1, 8) == 'Me:1 John Smith:2 Joan:3 Zed:4 Everyone:5', 'everyone has a place when there are enough')
  check(slots(1, 4) == 'Me:1 John Smith:2 +2:nil Everyone:5',
    'with too few places the first ones and everyone stay, and one place counts the rest')
  check(slots(4, 4) == 'Me:1 Zed:4 +2:nil Everyone:5', 'a chosen player the line would leave out takes a place')
  check(slots(5, 4) == 'Me:1 John Smith:2 +2:nil Everyone:5', 'everyone chosen changes no place')
end

do
  local row = { name = 'Text larger', detail = 'text', change = { { 'scale', 0.25 } } }
  local e = cat.settings({ row })[1]
  check(e.kind == 'setting' and e.name == 'Text larger' and #e.actions == 1, 'a Settings row is a row like the others')
  local sent = 0
  local p = cat.pending({ text = 'slomo 5', search = 'slomo', entry = e, action = e.actions[1],
    game = { slomo = 'Slomo' }, word = 'mp', typed = function() sent = sent + 1; return { line = 'x' } end })
  check(p.set == row and p.line == nil and sent == 0, 'a Settings row sends nothing, whatever was typed')
end

do
  local shipped = cat.words
  cat.words = { run = 'Los', change = 'Ändern' }
  check(cat.game_commands({ god = 'God' })[1].actions[1].label == 'Los'
    and cat.own({ { name = 'x', line = 'y' } })[1].actions[1].label == 'Los'
    and cat.macros({ { name = 'm' } })[1].actions[1].label == 'Los'
    and cat.settings({ { name = 's' } })[1].actions[1].label == 'Ändern',
    "a row's action is named in the settings' words")
  cat.words = shipped
end

do
  local gold = { key = 'item:gold', name = 'Gold', kind = 'item', args = {},
    actions = { { label = 'Give', line = 'Item gold 1' } } }
  local size = cat.settings({ { name = 'Text larger' } })[1]
  local rows = cat.with_pin({ gold, size })
  check(#gold.actions == 2 and gold.actions[2].pin == true and #size.actions == 1,
    'every row but a Settings row gets a Pin action, last')
  cat.with_pin(rows)
  check(#gold.actions == 2, 'and gets it once')
  local sent = 0
  local function state(action) return { text = 'gold', search = 'gold', entry = gold, action = action, word = 'mp',
    typed = function() sent = sent + 1 end } end
  local p = cat.pending(state(gold.actions[2]))
  check(p.pin == gold and p.line == nil and sent == 0, 'the Pin action hands back the row and sends nothing')
  check(cat.pending(state(gold.actions[1])).line == 'Item gold 1', 'the row beside it still sends its line')

  local lines = cat.pinned_lines({ 'item:gold', 'line:slomo 1', 'line:mp heal all' }, 'pinned line')
  check(#lines == 2 and lines[1].name == 'slomo 1' and lines[1].key == cat.line_key('slomo 1')
    and lines[1].kind == 'pinned' and lines[2].actions[1].line == 'mp heal all',
    'a pinned line is a row that runs it; a pinned row needs none')
  local went = cat.pending({ text = '', search = '', entry = lines[1], action = lines[1].actions[1], word = 'mp',
    typed = function(text) return { line = 'typed: ' .. text } end })
  check(went.line == 'typed: slomo 1' and went.keep == 'slomo 1', 'a pinned line goes the way a typed one does')
  check(names(cat.only({ gold, size, lines[1] }, { ['item:gold'] = 1, [lines[1].key] = 2 })) == 'Gold,slomo 1',
    'the Pinned tab holds only the pinned rows')

  local some = cat.items({ A = { label = 'Axe', category = 'Tools', published = true },
    B = { label = 'Bar', category = 'Resource', published = true },
    C = { label = 'Coal', category = 'Resource', published = true },
    D = { label = 'Dust', category = '', published = true } }, { { label = 'Give', line = 'Item {id} {count}' } })
  local cats = cat.categories(some, 'items: {count}')
  check(names(cats) == 'Resource,Tools' and cats[1].detail == 'items: 2' and cats[2].detail == 'items: 1',
    'the categories of the items shown, most items first; an item with none adds none')
  local c = cat.pending({ text = '', search = '', entry = cats[1], action = cats[1].actions[1], word = 'mp',
    typed = function() sent = sent + 1 end })
  check(c.fill == 'resource ' and c.line == nil and sent == 0, 'a category fills the search and sends nothing')
  check(names(cat.search(some, c.fill)) == 'Bar,Coal', "and that search finds the category's items")
  check(#cat.with_pin({ cats[1] })[1].actions == 1, 'a category is not for pinning')

  local tabs = { { label = 'All' }, { label = 'Items', kind = 'item' }, { label = 'Server', kind = 'server' },
    { label = 'Recent', kind = 'recent' }, { label = 'Pinned', pinned = true } }
  local empty = cat.empty_tabs(tabs, { gold }, 0)
  check(not empty[1] and not empty[2] and empty[3] and not empty[4] and empty[5],
    'a tab with no row of its kind, and Pinned with no pin, is not shown; All and Recent always are')
  check(not cat.empty_tabs(tabs, { gold }, 1)[5], 'Pinned shows once a row is pinned')
end

do
  local every = { action = true, target = true, amount = true }
  check(cat.walk(1, every) == 2 and cat.walk(2, every) == 3 and cat.walk(3, every) == 4 and cat.walk(4, every) == 1,
    'Tab walks list, action, who for, how many, and back to the list')
  check(cat.walk(1, { amount = true }) == 4 and cat.walk(2, { amount = true }) == 4,
    'a line the row does not have is passed over')
  check(cat.walk(1, {}) == 1 and cat.walk(3, nil) == 1, 'with no line under it Tab stays on the list')
  local amounts = { 1, 5, 10, 25, 100 }
  check(cat.step_amount(amounts, 5, 1) == 10 and cat.step_amount(amounts, 5, -1) == 1,
    'an amount steps to the next one offered')
  check(cat.step_amount(amounts, 1, -1) == 1 and cat.step_amount(amounts, 100, 1) == 100, 'and stops at the ends')
  check(cat.step_amount(amounts, 37, 1) == 100 and cat.step_amount(amounts, 37, -1) == 25,
    'from a typed number it goes to the nearest one offered that way')
end

if failures > 0 then os.exit(1) end
print('console catalog: ok')
