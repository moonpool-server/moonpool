-- Moonpool hotbar: lets the game show 10 hotbar slots on the player's own PC.
-- The server sets how many slots a player has (mod/MoonpoolHost/Scripts/toolbar.lua), and that count
-- reaches their PC. How many the hotbar draws is limited there by the character's
-- SN2PlayerMaxToolbarSize (8), which is not sent and is read once, as the character loads. So the
-- limit is raised on the character classes' defaults before that. It adds no slots by itself.
local SLOTS = 10
local NATIVE = '/Script/Subnautica2.Default__SN2PlayerCharacter'

local function valid(o)
  local ok, yes = pcall(function() return o and o:IsValid() end)
  return ok and yes == true
end
local function say(text) print('[MoonpoolHotbar] ' .. text .. '\n') end

-- Raises one class default. True when it was below SLOTS and now is not.
local function raise(default)
  local cap = tonumber(default.SN2PlayerMaxToolbarSize)
  if not cap or cap >= SLOTS then return false end
  default.SN2PlayerMaxToolbarSize = SLOTS
  return true
end

-- A character class loaded after the native default is raised takes its value from it; one loaded
-- before has its own copy, found in the object list.
local function raise_all()
  local raised = {}
  local native = StaticFindObject(NATIVE)
  if valid(native) and raise(native) then raised[#raised + 1] = 'SN2PlayerCharacter' end
  ForEachUObject(function(o)
    pcall(function()
      local name = o:GetFName():ToString()
      if name:find('^Default__.*Character') and raise(o) then raised[#raised + 1] = name:sub(10) end
    end)
  end)
  if #raised > 0 then say('limit raised to ' .. SLOTS .. ' for ' .. table.concat(raised, ', ')) end
end

-- At the menu only: the search takes a moment, and once a character is in it has nothing left to do.
local function tick()
  local pc = FindFirstOf('SN2PlayerController')
  local playing = valid(pc) and valid(pc.Pawn)
  if not playing then raise_all() end
  return playing
end

local finished = false
LoopAsync(5000, function()
  ExecuteInGameThread(function()
    if finished then return end
    local ok, done = pcall(tick)
    if not ok then say('stopped: ' .. tostring(done)) end
    finished = not ok or done
  end)
  return finished
end)
