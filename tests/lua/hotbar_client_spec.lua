-- Tests for client-mods/MoonpoolHotbar/Scripts/main.lua, run against a stand-in for the game.
local failures = 0
local function check(cond, what)
  if cond then print('ok ' .. what) else failures = failures + 1; print('not ok ' .. what) end
end
local function object(name, fields)
  local o = fields or {}
  o.IsValid = function() return true end
  o.GetFName = function() return { ToString = function() return name end } end
  return o
end

local native = object('Default__SN2PlayerCharacter', { SN2PlayerMaxToolbarSize = 8 })
local loaded = object('Default__BP_Character_01_C', { SN2PlayerMaxToolbarSize = 8 })
local bigger = object('Default__BP_Character_02_C', { SN2PlayerMaxToolbarSize = 12 })
local other = object('Default__BP_CharacterCreator_C')
local live = object('BP_Character_01_C_2147', { SN2PlayerMaxToolbarSize = 8 })
local searches, tick, controller = 0, nil, nil
_G.StaticFindObject = function() return native end
_G.ForEachUObject = function(f)
  searches = searches + 1
  for _, o in ipairs({ native, loaded, bigger, other, live }) do f(o) end
end
_G.FindFirstOf = function() return controller end
_G.ExecuteInGameThread = function(f) f() end
_G.LoopAsync = function(_, f) tick = f end
dofile('client-mods/MoonpoolHotbar/Scripts/main.lua')

check(tick() == false, 'at the menu it keeps looking')
check(native.SN2PlayerMaxToolbarSize == 10 and loaded.SN2PlayerMaxToolbarSize == 10, 'class defaults go to 10')
check(bigger.SN2PlayerMaxToolbarSize == 12, 'a higher limit is never lowered')
check(other.SN2PlayerMaxToolbarSize == nil, 'a class without the limit is left alone')
check(live.SN2PlayerMaxToolbarSize == 8, 'only defaults are written, not a character in play')
local late = object('Default__BP_Character_03_C', { SN2PlayerMaxToolbarSize = 8 })
loaded = late
tick()
check(late.SN2PlayerMaxToolbarSize == 10, 'a class that loads later at the menu is raised too')
controller = object('pc', { Pawn = live })
searches = 0
check(tick() == true and searches == 0, 'in the world it stops, without searching')

if failures > 0 then os.exit(1) end
print('hotbar client: ok')
