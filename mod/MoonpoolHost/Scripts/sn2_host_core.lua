-- Shared helpers for the mod's modules: logging, files, names, console lines and controller lookup.
local status = require('status')

local M = {}

local TAG = '[MoonpoolHost] '
local function log(msg) print(TAG .. msg .. '\n') end
M.log = log

local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end
M.valid = valid

function M.read_file(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local s = f:read('a')
  f:close()
  return s
end

local function to_str(v)
  if v == nil then return nil end
  if type(v) == 'string' then return v end
  local ok, s = pcall(function() return v:ToString() end)
  if ok then return s end
  return tostring(v)
end
M.to_str = to_str

local DIR
function M.configure(opts) DIR = opts.dir end
function M.cpath(...) return DIR .. '\\' .. table.concat({ ... }, '\\') end

-- GetPlayerName() answers nothing on the live build; PlayerNamePrivate does.
function M.ps_name(ps)
  local name
  pcall(function() name = to_str(ps:GetPlayerName()) end)
  if not name or name == '' then pcall(function() name = ps.PlayerNamePrivate:ToString() end) end
  if name == '' then name = nil end
  return name
end

-- Whether the controller has a cheat manager, the object the game runs console cheats through:
-- true or false, or nil when the game would not say (an error is not taken as "none").
function M.has_cheats(pc)
  local ok, has = pcall(function()
    local manager = pc.CheatManager
    if manager == nil then return false end
    return manager:IsValid() == true
  end)
  if not ok then return nil end
  return has
end
-- Takes the controller's cheat manager away; true only when it is known to have none afterwards.
function M.clear_cheats(pc)
  if not pcall(function() pc.CheatManager = nil end) then
    pcall(function() pc.CheatManager = CreateInvalidObject() end)
  end
  return M.has_cheats(pc) == false
end
-- Runs fn with a cheat manager on the controller. The public build gives players none, and the game
-- answers every cheat line with "Command not recognized" without one. One made here is taken away
-- again straight after, so no player is left with cheats of their own; one that was there stays.
-- Returns fn's pcall result. Call it on the game thread.
function M.with_cheats(pc, who, fn)
  local made = false
  if M.has_cheats(pc) == false then
    local ok, err = pcall(function()
      local class = pc.CheatClass
      if not valid(class) then error('the controller names no cheat class') end
      local manager = StaticConstructObject(class, pc)
      if not valid(manager) then error('the cheat manager was not made') end
      made = true
      pc.CheatManager = manager
    end)
    if not ok then log('cheats: none for ' .. who .. ', the game will not know the line: ' .. tostring(err)) end
  end
  local ok, err = pcall(fn)
  if made and not M.clear_cheats(pc) then log('cheats: COULD NOT TAKE BACK the cheat manager of ' .. who) end
  return ok, err
end
-- A console line run server-side as that player; the game's reply goes to its own log. A player
-- whose character is not in the world yet (still loading in) is skipped: the game's own commands
-- read the character without checking, and one run that early crashed the host.
-- done (optional) is called on the game thread with true once the line was sent, false if it was not.
-- bodyless: run it without a character too. Only for the mod's own clock, frame-rate and autosave lines
-- as the host, which has no character on the public build.
function M.run_as(pc, line, why, done, bodyless)
  ExecuteInGameThread(function()
    local body = false
    pcall(function() body = pc:IsValid() and (bodyless or pc.Pawn:IsValid()) end)
    if not body then
      log('console as ' .. why .. ' skipped, not in the world yet: ' .. line)
      if done then done(false) end
      return
    end
    log('console as ' .. why .. ': ' .. line .. ' (game reply lines follow in the game log)')
    local ksl = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
    local ok, err = M.with_cheats(pc, why, function() ksl:ExecuteConsoleCommand(pc:GetWorld(), line, pc) end)
    if not ok then log('console as ' .. why .. ' failed: ' .. tostring(err)) end
    if done then done(ok) end
  end)
end

-- Controller lookup by name through a path cache the roster rebuild replaces; a miss falls back
-- to one FindAllOf unless cached_only.
local controller_paths = {}
function M.set_controller_cache(tbl) controller_paths = tbl end
function M.controller_named(name, cached_only)
  local path = controller_paths[name]
  local pc
  if path then pcall(function() pc = StaticFindObject(path) end) end
  if valid(pc) then return pc end
  if cached_only then return nil end
  local ok, all = pcall(FindAllOf, 'PlayerController')
  if not ok or not all then return nil end
  for _, found in ipairs(all) do
    if valid(found) then
      local found_name, found_path
      pcall(function() found_name = M.ps_name(found.PlayerState); found_path = status.object_path(found) end)
      if found_name and found_path then controller_paths[found_name] = found_path end
      if found_name == name then pc = found end
    end
  end
  return valid(pc) and pc or nil
end

return M
