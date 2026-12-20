-- recipe.lua: what the container adds to MoonpoolHost: the moonpool control queue, status.json,
-- the idle freeze and the player commands. Hosting itself stays in main.lua. Original code, MIT.
local json = require('json')
local audit = require('audit')
local protocol = require('protocol')
local status = require('status')
local host_core = require('sn2_host_core')
local controller_named = host_core.controller_named
local idle = require('idle')
local save_policy = require('save_policy')
local access = require('access')
local voice_range = require('voice_range')
local trail = require('trail')
local toolbar = require('toolbar')
local notify = require('notify')
local hosted_poll_gate = require('hosted_poll')

local log = host_core.log
-- GetFullName() is "<Class> <path>"; StaticFindObject takes the path alone.
local object_path = status.object_path

-- Configuration --------------------------------------------------------------

local DEFAULTS = {
  control_dir = (function()
    -- The launcher exports both; DATA_DIR differs per image (/data, /home/container).
    local c = os.getenv('SN2_CONTROL_WIN'); if c and c ~= '' then return c end
    local d = os.getenv('SN2_DATA_WIN'); if d and d ~= '' then return d .. '\\control' end
    return 'Z:\\data\\control' -- outside the container only
  end)(),
  poll_ms = 2000,
  -- Seconds between two in-game "!" admin commands: each can stall the server for a second or two.
  admin_gap_s = 10,
  host = {
    save_slot = 'Slot1',
    max_players = 4,
  },
  enabled_commands = { 'status', 'players', 'kick', 'save', 'slots', 'friend_code' },
}

local read_file = host_core.read_file

local function merge(base, over)
  for k, v in pairs(over) do
    if type(v) == 'table' and type(base[k]) == 'table' and #v == 0 and next(v) ~= nil then
      merge(base[k], v)
    else
      base[k] = v
    end
  end
  return base
end

local function load_config()
  local cfg = merge({}, DEFAULTS)
  cfg.host = merge({}, DEFAULTS.host)
  -- config.json sits next to Scripts/ in the mod folder; UE4SS runs with the
  -- game's Win64 folder as working directory.
  local raw = read_file('ue4ss-exp\\Mods\\MoonpoolHost\\config.json')
    or read_file('ue4ss\\Mods\\MoonpoolHost\\config.json')
  if raw then
    local ok, parsed = pcall(json.decode, raw)
    if ok and type(parsed) == 'table' then
      merge(cfg, parsed)
    else
      log('config.json unreadable, using defaults: ' .. tostring(parsed))
    end
  end
  local enabled = {}
  for _, name in ipairs(cfg.enabled_commands) do
    if protocol.ALLOWLIST[name] then enabled[name] = true
    else log('ignoring unknown command in config: ' .. tostring(name)) end
  end
  cfg.enabled_set = enabled
  return cfg
end

local CFG = load_config()
local GAME_BUILD_ID = os.getenv('SN2_GAME_BUILD_ID') or 'unknown'
local HOST_NAME = os.getenv('SN2_HOST_NAME') or 'SN2 Host'
-- PLAYER_SLOTS + 1 from the launcher: the host account holds a player slot.
local env_limit = tonumber(os.getenv('SN2_SESSION_LIMIT') or '')
if env_limit and env_limit >= 2 and env_limit <= 64 then CFG.host.max_players = env_limit end
local DIR = os.getenv('SN2_CONTROL_WIN') or CFG.control_dir
-- The admin audit log (audit.lua), beside the server's other logs in the data volume.
local DATA_WIN = os.getenv('SN2_DATA_WIN') or ''
local AUDIT = DATA_WIN ~= '' and (DATA_WIN .. '\\logs\\admin-audit.log') or nil
local function audited(who, eos, line, result, said)
  if not AUDIT then return end
  local ok, err = audit.append(AUDIT, audit.entry(os.time(), who, eos, line, result, said))
  if not ok then log('audit: not written: ' .. tostring(err)) end
end
if CFG.control_dir ~= DEFAULTS.control_dir then DIR = CFG.control_dir end
host_core.configure({ dir = DIR })
local cpath = host_core.cpath

local function write_atomic(dest, tbl)
  local tmp = cpath('tmp', 'mod-' .. tostring(os.time()) .. '-' .. tostring(math.random(1, 1e9)) .. '.json')
  local encoded = json.encode(tbl)
  if dest:find('\\outbox\\', 1, true) and #encoded > protocol.MAX_RESPONSE_BYTES then
    local id = dest:match('\\([0-9a-f]+)%.json$') or ''
    encoded = json.encode(protocol.result(id, false, {}, 'response_too_large', GAME_BUILD_ID))
  end
  local f, err = io.open(tmp, 'wb')
  if not f then log('cannot write ' .. tmp .. ': ' .. tostring(err)); return false end
  f:write(encoded)
  f:close()
  os.remove(dest)
  local ok, rerr = os.rename(tmp, dest)
  if not ok then log('rename failed ' .. dest .. ': ' .. tostring(rerr)); os.remove(tmp) end
  return ok
end

local function answer(id, ok, data, err)
  return protocol.result(id, ok, data, err, GAME_BUILD_ID)
end

-- Game objects ---------------------------------------------------------------

local valid = host_core.valid
local to_str = host_core.to_str

local function find(class)
  local ok, obj = pcall(FindFirstOf, class)
  if ok and valid(obj) then return obj end
  return nil
end

local state = { started = os.time() }
-- Player limits: the subsystem's MaxSessionPlayerCount and the lobby game mode's GameSession.MaxPlayers.
local function read_limits(sub, gm)
  local r = {}
  pcall(function() r.max_session_player_count = sub.MaxSessionPlayerCount end)
  pcall(function() r.game_session_max_players = gm.GameSession.MaxPlayers end)
  return r
end

local function set_limits(sub, gm, cap)
  if sub then pcall(function() sub.MaxSessionPlayerCount = cap end) end
  if gm then pcall(function() gm.GameSession.MaxPlayers = cap end) end
  local r = read_limits(sub, gm)
  log(string.format('player limit %d: MaxSessionPlayerCount=%s GameSession.MaxPlayers=%s',
    cap, tostring(r.max_session_player_count), tostring(r.game_session_max_players)))
  return r
end

-- An explicit save name wins, then SAVE_SELECT, then the newest .sav, then the new-world slot.
local function pick_save(explicit)
  if explicit and explicit ~= '' then return explicit end
  local sel = (read_file(cpath('SAVE_SELECT')) or ''):match('^%s*([%w_%-]+)%s*$')
  if sel then return sel end
  local dir = os.getenv('SN2_SAVE_WIN')
  if dir then
    local p = io.popen('dir /b /o-d "' .. dir .. '\\*.sav" 2>nul')
    if p then
      for line in p:lines() do
        local name = line:match('^(.-)%.sav%s*$')
        if name and not name:match('Settings$') and not name:match('Cache$')
          and not name:match('SavedState$') then p:close(); return name end
      end
      p:close()
    end
  end
  return CFG.host.save_slot
end
_G.SN2_PICK_SAVE = pick_save

-- Commands -------------------------------------------------------------------

local ps_name = host_core.ps_name

local function players(refresh)
  if refresh then status.invalidate() end
  return status.players(to_str)
end

local handlers = {
  status = function()
    return true, { uptime_s = os.time() - state.started, hosted = _G.SN2_HOSTED == true }
  end,
  players = function() return true, { players = players(true) } end,
}
_G.SN2_HANDLERS = handlers -- read by tests/lua/host_behaviour_spec.lua

handlers.save = function()
  local pc = controller_named(HOST_NAME)
  if not pc then return false, nil, 'host_controller_not_found' end
  local component
  pcall(function() component = pc.SaveCommunication end)
  if not valid(component) then return false, nil, 'save_communication_not_found' end
  local ok, err = pcall(function() component:TriggerAsyncAutoSaveGame(true) end)
  if not ok then
    log('forced save request failed: ' .. tostring(err))
    return false, nil, 'save_request_failed:' .. tostring(err)
  end
  log('forced save requested on the host controller')
  return true, { forced = true, queued = true }
end

local run_as = host_core.run_as

-- Reached from the control queue (already checked by protocol.validate) and from !cmd: either way
-- the line must be one command.
handlers.player = function(args)
  if not protocol.console_line_ok(args.command) then return false, nil, 'bad_console_line' end
  local pc = controller_named(args.player)
  if not pc then return false, nil, 'unknown_player' end
  run_as(pc, args.command, args.player)
  return true, { player = args.player, command = args.command, queued = true }
end

handlers.kick = function(args)
  if not controller_named(args.player) then return false, nil, 'unknown_player' end
  return handlers.player({ player = HOST_NAME, command = 'KickPlayer ' .. args.player })
end

-- settings.yaml (settings.lua): read once hosted and on `moonpool settings apply`; only a key
-- with a verified command runs, as the host's own controller.
local settings = require('settings')
local set_weather -- defined beside the weather readback below
local settings_block, settings_readback -- defined beside the readbacks below
local function apply_settings(why)
  local cfg, err = settings.parse(read_file(cpath('settings.yaml')))
  if not cfg then
    log('settings (' .. why .. '): ' .. err)
    state.settings = nil
    return nil, err
  end
  local p = settings.plan(cfg)
  local host_pc = #p.apply > 0 and controller_named(HOST_NAME) or nil
  local ran = {}
  for _, a in ipairs(p.apply) do
    if a.key == 'weather' then
      local ok, miss = set_weather(a.line)
      if ok then
        ran[#ran + 1] = a
      else
        p.refused[#p.refused + 1] = { key = a.key, value = a.value, desired = a.desired, reason = miss }
      end
    elseif host_pc then
      run_as(host_pc, a.line, 'settings ' .. a.key, nil, true)
      -- The idle freeze owns the clock while nobody is in, so it is handed the operator's hold.
      if a.key == 'daylight' then state.daylight_frozen = (a.line == 'FreezeTime') end
      ran[#ran + 1] = a
    else
      p.refused[#p.refused + 1] = { key = a.key, value = a.value, desired = a.desired,
        reason = 'host controller not found' }
    end
  end
  p.apply = ran
  for _, r in ipairs(p.refused) do
    log(string.format('settings (%s): %s=%s refused: %s', why, r.key, tostring(r.value), r.reason))
  end
  log(string.format('settings (%s): %d applied, %d refused', why, #p.apply, #p.refused))
  -- Every status write judges the readbacks against this submission; nothing applies it again.
  state.settings = { plan = p, track = settings.submission(p) }
  return p
end
-- What was asked, what ran, what was refused and why, and what the readbacks show now.
-- `verified_at` is set by a status write, never by this answer.
handlers.settings = function()
  local p, err = apply_settings('moonpool')
  if not p then return false, nil, err end
  local block = settings_block(settings_readback())
  local a = { requested = {}, submitted = {}, refused = {}, observed = {}, settings = {}, values = block.values }
  for _, v in ipairs(p.values) do
    a.requested[#a.requested + 1] = { key = v.key, value = v.value, desired = v.desired }
  end
  for _, x in ipairs(p.apply) do a.submitted[#a.submitted + 1] = { key = x.key, value = x.desired } end
  for _, r in ipairs(p.refused) do a.refused[#a.refused + 1] = { key = r.key, value = r.value, reason = r.reason } end
  for _, k in ipairs(settings.KEYS) do
    local row = block[k]
    if row then
      a.settings[k] = row
      if row.observed ~= json.null then a.observed[k] = row.observed end
    end
  end
  return true, a
end

-- The game's saved signal store (UWEPingSystemComponent) and one location ping in it.
local ping_store_name
local function saved_ping_store()
  if ping_store_name then
    local object = StaticFindObject(ping_store_name)
    if valid(object) then return object end
  end
  local object = find('UWEPingSystemComponent')
  if valid(object) then
    local full = to_str(object:GetFullName())
    ping_store_name = full and full:match('^%S+%s+(.+)$') or full
    return object
  end
end
local LOCATION_PING = '/Game/Data/Pings/DA_LocationPing.DA_LocationPing'
local function add_location_ping(store, name, pos, tracking, color)
  local data = StaticFindObject(LOCATION_PING)
  if not valid(data) then return nil, 'location ping data unavailable' end
  local out = {}
  -- UE4SS fills an FStructProperty out parameter into the table passed in.
  -- The last argument, bShouldSave, came with public build 27219222: these signals last only while the
  -- two players are apart, so they are kept out of the save. A build without it takes ten.
  local ok, err = pcall(function()
    store:AddPing(pos, FText(name), data, 0.0, nil, tracking, out, false, tracking ~= nil, color, false)
  end)
  if not ok and tostring(err):find('expected 10 parameters', 1, true) then
    ok, err = pcall(function()
      store:AddPing(pos, FText(name), data, 0.0, nil, tracking, out, false, tracking ~= nil, color)
    end)
  end
  if not ok then return nil, err end
  return out
end

-- moonpool diag friend-code (EXPERIMENTAL): the Sonar code from the game's Friends view model.
local friend_code = require('friend_code')
local SONAR_FILE = cpath('sonar-code.txt')
local FRIENDS_SCREEN = '/Game/Blueprints/UI/Friends/WBP_InGameFriends.WBP_InGameFriends_C'
-- A kept code is shown only for the account that made it.
local HOST_SID = os.getenv('SN2_HOST_STEAMID') or ''
do
  local kept, sid = (read_file(SONAR_FILE) or ''):match('^%s*(%S+)%s+(%d+)%s*$')
  if HOST_SID ~= '' and sid == HOST_SID and friend_code.is_code(kept) then state.friend_code = kept end
end
local FC_GAME = {
  find_vm = function() local v = FindFirstOf('SN2InGameFriendScreenViewModel'); return valid(v) and v or nil end,
  others = function()
    local n = 0
    for _, p in ipairs(players()) do if p.name ~= HOST_NAME then n = n + 1 end end
    return n
  end,
  call = function(vm, f) return pcall(function() vm[f](vm) end) end,
  read = function(vm, p)
    local v; pcall(function() v = to_str(vm[p]) end)
    return v
  end,
  props = function(vm)
    local names = {}
    pcall(function()
      vm:GetClass():ForEachProperty(function(prop) names[#names + 1] = prop:GetFName():ToString() end)
    end)
    return names
  end,
  -- Headless, so the Friends screen is built the game's way: its widget, which owns the view model.
  open_screen = function()
    local pc = FindFirstOf('PlayerController')
    if not valid(pc) then return false, 'no player controller' end
    local cls = StaticFindObject(FRIENDS_SCREEN)
    if not valid(cls) and type(_G.LoadAsset) == 'function' then
      pcall(function() cls = _G.LoadAsset(FRIENDS_SCREEN) end)
    end
    if not valid(cls) then return false, 'no Friends screen class' end
    local lib = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
    if not valid(lib) then return false, 'no widget library' end
    local ok, err = pcall(function()
      local w = lib:Create(pc, cls, pc)
      if not valid(w) then error('Create returned nothing') end
      w:AddToViewport(0)
      state.friend_screen = w
    end)
    if not ok then return false, tostring(err) end
    return true
  end,
  close_screen = function()
    local w = state.friend_screen
    state.friend_screen = nil
    if valid(w) then pcall(function() w:RemoveFromParent() end) end
  end,
}
local FC_HINT = 'the game made no code; the guide says what a headless host can do'
handlers.friend_code = function(args)
  ExecuteInGameThread(function()
    local job, why = friend_code.start(FC_GAME, args.force == true)
    if not job then
      log('friend-code: refused: ' .. tostring(why) .. (why == 'no_view_model' and ('; ' .. FC_HINT) or ''))
      return
    end
    log(job.how == 'opened' and 'friend-code: opened the Friends screen the way a click does'
      or 'friend-code: requested from the open Friends screen')
    -- Set on the game thread after the loop returns, so the next round ends the loop.
    local done = false
    LoopAsync(2000, function()
      if done then return true end
      ExecuteInGameThread(function()
        if done then return end
        local code, how = friend_code.poll(FC_GAME, job)
        if code then
          state.friend_code = code
          if HOST_SID ~= '' then
            local f = io.open(SONAR_FILE, 'wb')
            if f then f:write(code, ' ', HOST_SID, '\n'); f:close() end
          end
          log('friend-code: ' .. code .. ' (' .. how .. ')')
          done = true
        elseif how == 'view_model_gone' then
          log('friend-code: the Friends screen closed before a code came; ' .. FC_HINT)
          done = true
        elseif how == 'timeout' then
          log('friend-code: no answer in ' .. friend_code.MAX_TICKS * 2 .. ' s; ' .. FC_HINT)
          done = true
        end
        if done then friend_code.finish(FC_GAME, job) end
      end)
      return done
    end)
  end)
  return true, { queued = true, experimental = true }
end

-- Shared unlocks (unlock_replay.lua): the host's unlocks are sent to every player, and a joiner
-- gets the starter set plus all of them as one batch.
local unlocks = require('unlock_replay')
local UNLOCK_REPLAY_ENABLED = (os.getenv('SN2_UNLOCK_REPLAY') or 'true') ~= 'false'
local function prev_status()
  local raw = read_file(cpath('status.json'))
  if not raw then return nil end
  local ok, t = pcall(json.decode, raw)
  return ok and t or nil
end
unlocks.interval = unlocks.interval_ms(os.getenv('SN2_UNLOCK_INTERVAL_MS'))
local UNLOCKS = unlocks.seed(state.save or os.getenv('SN2_SAVE_NAME') or 'newest', prev_status())
local asset_index -- the join replay's name lookups, defined with the index below
local UNLOCK_GAME = {
  -- Lines go `interval` ms apart (UNLOCK_INTERVAL_MS): a 20 ms burst froze the client's toolbar.
  send = function(player, lines, interval)
    local pc = controller_named(player, true)
    if not pc then log('unlocks: ' .. player .. ' gone before ' .. #lines .. ' lines'); return end
    local ksl = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
    local world = pc:GetWorld()
    local failed, total = 0, #lines
    log(string.format('unlocks: %d lines to %s, %d ms apart', total, player, interval or 0))
    for _, item in ipairs(unlocks.schedule(lines, interval or 0)) do
      ExecuteWithDelay(item.at, function() ExecuteInGameThread(function()
        local ok, err = pcall(function()
          if not valid(pc) then error('controller gone') end
          local sent, why = host_core.with_cheats(pc, player, function()
            ksl:ExecuteConsoleCommand(world, item.line, pc)
          end)
          if not sent then error(why) end
        end)
        if not ok then
          failed = failed + 1
          if failed == 1 then log('unlocks: ' .. item.line .. ' as ' .. player .. ' failed: ' .. tostring(err)) end
        end
        if item.at == (total - 1) * (interval or 0) and failed > 1 then
          log('unlocks: ' .. failed .. ' of ' .. total .. ' lines failed as ' .. player)
        end
      end) end)
    end
  end,
  now = function() return os.time() * 1000 end,
  has_body = function(player)
    local pc = controller_named(player)
    local b = false
    if pc then
      pcall(function() local pw = pc.PlayerState.PawnPrivate; b = pw ~= nil and pw:IsValid() end)
      if not b then pcall(function() b = valid(pc.Pawn) end) end
    end
    return b
  end,
  -- FNames compare without case, so the game's own spelling is returned.
  exists = function(name)
    local idx = asset_index()
    return idx and idx.names[tostring(name):lower()] or false
  end,
  log = log,
}
-- One FindAllOf('DataAsset') builds every lookup: walking all objects per name froze the game
-- thread for a minute on a join and crashed UE4SS. Rebuilt at most once a minute on a scan miss.
local ASSET_INDEX, ASSET_INDEX_AT = nil, -60
local ITEM_MARK = '_ItemType'  -- in the name of every item type's data
local function build_asset_index()
  local idx, names, scans, classes = { names = {}, scans = {}, items = {}, classes = {} }, 0, 0, 0
  local ksl = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
  local started = os.clock()
  local ok, all = pcall(FindAllOf, 'DataAsset')
  for _, o in ipairs(ok and type(all) == 'table' and all or {}) do
    local short; pcall(function() short = o:GetFName():ToString() end)
    if type(short) == 'string' and short ~= '' then
      local k = short:lower()
      if not idx.names[k] then idx.names[k] = short; names = names + 1 end
      local base = short:match('^DA_(.+)_ItemType$')
      if base then
        local display
        for _, field in ipairs({ 'DisplayName', 'Name' }) do
          if not display then pcall(function() display = o[field]:ToString() end) end
        end
        if type(display) ~= 'string' or display == '' then display = base:gsub('_', ' '):gsub('(%l)(%u)', '%1 %2') end
        idx.items[#idx.items + 1] = { id = short, name = display }
      end
      -- What an item puts in the world when spawned, from its own data: the class's name. Every item
      -- type, the game's test ones too, so that whatever its Spawn list can make can be undone.
      if short:find(ITEM_MARK, 1, true) then
        local class
        for _ = 1, 3 do  -- calls into the game fail now and then
          if not class then
            pcall(function()
              class = ksl:Conv_SoftClassReferenceToString(o.ActorClass):ToString():match('([%w_]+)$')
            end)
          end
        end
        if class then idx.classes[k] = class; classes = classes + 1 end
      end
      if short:match('^DA_.+_ScanData$') then
        local okn, display = pcall(function() return o.Name:ToString() end)
        if okn and type(display) == 'string' and display ~= '' then
          local list = idx.scans[display] or {}
          idx.scans[display] = list
          local seen = false
          for _, a in ipairs(list) do if a == short then seen = true end end
          if not seen then list[#list + 1] = short; scans = scans + 1 end
        end
      end
    end
  end
  log(string.format('asset index: %d data assets, %d scan data, %d spawn classes, %.0f ms', names, scans, classes,
    (os.clock() - started) * 1000))
  return idx
end
asset_index = function(rebuild)
  if (not ASSET_INDEX or rebuild) and os.time() - ASSET_INDEX_AT >= 60 then
    ASSET_INDEX_AT = os.time()
    local ok, idx = pcall(build_asset_index)
    if ok then ASSET_INDEX = idx else log('asset index failed: ' .. tostring(idx)) end
  end
  return ASSET_INDEX
end
UNLOCK_GAME.scan_assets = function(display)
  local idx = asset_index()
  if idx and not idx.scans[display] then idx = asset_index(true) end
  return idx and idx.scans[display] or {}
end
_G.SN2_UNLOCK_GAME = UNLOCK_GAME -- read by tests/lua/host_behaviour_spec.lua
_G.SN2_ASSET_INDEX_RESET = function() ASSET_INDEX, ASSET_INDEX_AT = nil, -60 end -- tests only
-- Named players whose controller exists, so the Unlock lines can run as them.
local function player_names()
  local out = {}
  for _, p in ipairs(players()) do
    if p.name ~= '?' and controller_named(p.name, true) then out[#out + 1] = p.name end
  end
  return out
end
local function unlock_line(l)
  local piece = unlocks.line(UNLOCKS, l)
  if piece then unlocks.broadcast(UNLOCK_GAME, piece, player_names(), HOST_NAME) end
  local scan = unlocks.scan(UNLOCKS, l)
  if scan then unlocks.scan_broadcast(UNLOCKS, UNLOCK_GAME, scan, player_names(), HOST_NAME) end
end
handlers.unlocks = function(args)
  if not UNLOCK_REPLAY_ENABLED then return false, nil, 'disabled_by_config' end
  local who = args.player
  if who and not controller_named(who) then return false, nil, 'unknown_player' end
  local targets = {}
  if who then targets = { who } else
    for _, n in ipairs(player_names()) do if n ~= HOST_NAME then targets[#targets + 1] = n end end
  end
  ExecuteInGameThread(function()
    for _, n in ipairs(targets) do unlocks.replay(UNLOCKS, UNLOCK_GAME, n) end
  end)
  return true, { players = targets, starter = unlocks.STARTER, pieces = UNLOCKS.pieces,
    scans = UNLOCKS.scans, queued = true }
end

-- moonpool server slots N: the live limit until the next start, read back.
handlers.slots = function(args)
  local cap = idle.session_limit(args.slots)
  if not cap then return false, nil, 'slots_out_of_range' end
  local sub, gm = find('UWEOnlineSessionSubsystem'), find('BP_ClientLobbyGameMode_C')
  local r = set_limits(sub, gm, cap)
  local world
  if not gm then
    local gs = find('GameSession')
    if gs then
      pcall(function() gs.MaxPlayers = cap end)
      pcall(function() world = gs.MaxPlayers end)
    end
  end
  CFG.host.max_players, state.player_slots = cap, args.slots
  local took = {
    lobby_subsystem = r.max_session_player_count == cap,
    lobby_game_session = gm ~= nil and r.game_session_max_players == cap,
    world_game_session = world == cap,
  }
  log(string.format('slots %d (limit %d): MaxSessionPlayerCount=%s lobby MaxPlayers=%s world MaxPlayers=%s',
    args.slots, cap, tostring(r.max_session_player_count),
    tostring(r.game_session_max_players), tostring(world)))
  return true, { slots = args.slots, limit = cap, read_back = {
    max_session_player_count = r.max_session_player_count,
    lobby_game_session_max_players = r.game_session_max_players,
    world_game_session_max_players = world }, took = took }
end

-- In-game administration through the PDA's Signals > EDIT screen. The hook copies plain values;
-- the work waits for the next game-thread poll.
local admin_signal = require('admin_signal')
local admin_pace = require('admin_pace')
local console = require('console')
-- The admin console's words and replies: the shipped console.json, then the host's own
-- console.local.json (copied from the data volume by install-ue4ss.sh) over it, key by key.
local function load_catalog()
  local cat = {}
  for _, dir in ipairs({ 'ue4ss-exp', 'ue4ss' }) do
    local base = dir .. '\\Mods\\MoonpoolHost\\'
    local raw = read_file(base .. 'console.json')
    if raw then
      local ok, c = pcall(json.decode, raw)
      if ok and type(c) == 'table' then cat = c end
      local own = read_file(base .. 'console.local.json')
      local okl, o = pcall(json.decode, own or '')
      if own and okl and type(o) == 'table' then
        console.merge(cat, o)
      elseif own then
        log('console: console.local.json is not JSON; using the shipped words')
      end
      break
    end
  end
  return cat
end
local CATALOG = load_catalog()
local CONSOLE = console.new(CATALOG)
local EOS_BY_NAME = {} -- from the game log's login lines, for the console's who
local ADMIN = admin_signal.new({ console_word = CATALOG.signal_word, admins = os.getenv('SN2_ADMINS') or '',
  prefix = os.getenv('SN2_ADMIN_PREFIX') or '!' })
local ADMIN_HOOK = '/Script/UWEPingSystem.UWEPingSystemCommandComponent:ServerSetPingDisplayName'
local COLOR_HOOK = '/Script/UWEPingSystem.UWEPingSystemCommandComponent:ServerSetThumbnailColor'
local admin_queue = admin_pace.new(tonumber(CFG.admin_gap_s) or 10)
-- Cheat lines an admin's game forwards (a typed line, a pick, each line of a macro) have their own
-- queue, so a macro is not cut off after three lines nor spread over a minute (console.json).
local cheat_queue = admin_pace.new(tonumber(CATALOG.cheat_gap_s) or 1, tonumber(CATALOG.cheat_per_sender))
local admin_hooked, color_hooked = false, false
-- The answer stays on the signal this long, then its own name and colour come back.
local REPLY_SECONDS = 8
local admin_restores = {} -- guid key -> { ping, name, color, at }
local admin_colors = {}   -- guid key -> { color, at }: the colour picked in the same EDIT

-- A hook's parameters live only for the call, so its structs are copied out.
local function guid_copy(g) return { A = g.A, B = g.B, C = g.C, D = g.D } end
local function guid_key(g) return string.format('%d:%d:%d:%d', g.A, g.B, g.C, g.D) end
local function color_copy(c) return { R = c.R, G = c.G, B = c.B, A = c.A } end
local GREEN, RED = { R = 0.1, G = 0.8, B = 0.2, A = 1.0 }, { R = 0.9, G = 0.1, B = 0.1, A = 1.0 }

local function admin_identity(component)
  local name, connection
  pcall(function()
    local ps
    pcall(function() ps = component.PlayerState end)
    if not ps or not ps:IsValid() then ps = component:GetOwner().PlayerState end
    name = ps_name(ps)
  end)
  pcall(function()
    local pc = component:GetOwner()
    if not pc.NetConnection then pc = pc:GetOwner() end
    connection = pc.NetConnection:GetFName():ToString()
  end)
  return { name = name or '?', eos = admin_signal.connection_id(ADMIN, connection) }
end

local function admin_settings(key, value)
  local line = settings.VERIFIED[key] and settings.VERIFIED[key](value)
  if not line then return false, nil, 'value out of range' end
  if key == 'weather' then
    local ok, why = set_weather(line)
    return ok, ok and { value = line } or nil, why
  end
  local pc = controller_named(HOST_NAME)
  if not pc then return false, nil, 'host controller not found' end
  run_as(pc, line, 'in-game admin ' .. key)
  return true, { value = value }
end

-- The game's own console commands: the functions of the host's cheat manager class and of every
-- class it is built on, read once from the class itself. Empty until the host has a controller.
local command_list
local function command_index()
  if command_list then return command_list end
  local out, seen = {}, {}
  -- Every function owned by a cheat manager class, found through the object list. Walking the class
  -- (ForEachFunction, GetSuperStruct) crashed the loader on public build 26494769, whose class layout
  -- it does not read right; the object list it does.
  local ok, err = pcall(function()
    ForEachUObject(function(o)
      local cn, owner
      pcall(function() cn = o:GetClass():GetFName():ToString() end)
      if cn ~= 'Function' then return end
      pcall(function() owner = o:GetOuter():GetFName():ToString() end)
      if owner and owner:find('CheatManager', 1, true) then
        local name = o:GetFName():ToString()
        if not seen[name] then seen[name] = true; out[#out + 1] = { id = name, name = name } end
      end
    end)
  end)
  if not ok or #out == 0 then return {}, err end
  table.sort(out, function(x, y) return x.name < y.name end)
  log('console: ' .. #out .. ' game commands indexed')
  command_list = out
  return out
end

-- Read ahead of the first console line, once the host is in the world, so that line does not wait.
local command_tries = 0
LoopAsync(5000, function()
  if not _G.SN2_HOSTED then return false end
  ExecuteInGameThread(function()
    if command_list then return end
    local _, err = command_index()
    command_tries = command_tries + 1
    if not command_list and command_tries == 12 then
      log('console: the game command list could not be read: ' .. tostring(err))
    end
  end)
  return command_list ~= nil or command_tries >= 12
end)

-- The world tags that are on, of those console.json names (tags): the game answers for one tag at a
-- time through the host's cheat manager, and has no call that lists them. nil when it cannot be asked.
local function world_tags()
  local cm
  pcall(function() cm = controller_named(HOST_NAME).CheatManager end)
  if not (cm and cm:IsValid()) then return nil end
  local on = {}
  for _, name in ipairs(CATALOG.tags or {}) do
    local ok, set = pcall(function() return cm:HasGlobalTag({ TagName = FName(name) }) end)
    if not ok then return nil end
    if set then on[#on + 1] = { id = name, name = name } end
  end
  return on
end

-- Undo: the nearest thing of the class the player's spawn created, within undo.within_m of them, is
-- taken out of the world. Places are read as status.json reads them (status.loc): off the root
-- component, because K2_GetActorLocation fails on this build; a thing attached to another reads its
-- place relative to it. Returns the line to answer with.
local function remove_nearest(player, what)
  local limit = tonumber(CATALOG.undo and CATALOG.undo.within_m) or 100
  local best, best_m, seen = nil, nil, 0
  local pc = controller_named(player)
  local pawn
  pcall(function() pawn = pc.Pawn end)
  local here = valid(pawn) and status.loc(pawn)
  local ok, all = pcall(FindAllOf, what.class)
  for _, actor in ipairs(here and ok and type(all) == 'table' and all or {}) do
    local at = valid(actor) and status.loc(actor)
    if at then
      seen = seen + 1
      local m = math.sqrt((at.x - here.x) ^ 2 + (at.y - here.y) ^ 2 + (at.z - here.z) ^ 2) / 100
      if m <= limit and (not best_m or m < best_m) then best, best_m = actor, m end
    end
  end
  local gone = best and pcall(function() best:K2_DestroyActor() end)
  log(string.format('console: undo for %s: %s, %d in the world, %s', player, what.class, seen,
    not here and 'the player has no place' or not best and ('none within ' .. limit .. ' m')
    or string.format('%s at %.0f m', gone and 'removed' or 'NOT removed', best_m)))
  if not gone then return console.msg(CONSOLE, 'undo_gone', { name = what.name, meters = limit }) end
  return console.msg(CONSOLE, 'undo_done', { name = what.name, meters = math.floor(best_m + 0.5) })
end

-- What the console can see, read from the live game when a line comes in.
-- The game's own Item and Spawn lists, as its cheat panel builds them: the panel is made for the host's
-- own player and its list handlers run, as a click on their buttons runs them; each list's command and
-- the data names it holds are read, and the list is closed. Read once, the first time a command takes
-- its line from them (console.json from_lists), on the game thread.
local GAME_LISTS
local LIST_PANEL = '/Game/Blueprints/UI/Cheat/WBP_CheatInput.WBP_CheatInput_C'
local LIST_HANDLER = 'BndEvt__WBP_CheatInput_%s_K2Node_ComponentBoundEvent_%d'
  .. '_CommonButtonBaseClicked__DelegateSignature'
local LISTS = { { word = 'item', button = 'ItemButton', event = 0 },
  { word = 'spawn', button = 'SpawnButton', event = 4 } }
local function game_lists()
  if GAME_LISTS then return GAME_LISTS end
  local out = {}
  local ok, err = pcall(function()
    local pc = controller_named(HOST_NAME)
    local cls = StaticFindObject(LIST_PANEL)
    local lib = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
    local system = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
    if not (pc and pc:IsValid() and cls and cls:IsValid() and lib and lib:IsValid()) then return end
    local panel = lib:Create(pc, cls, pc)
    if not (panel and panel:IsValid()) then return end
    for _, def in ipairs(LISTS) do
      local button = panel[def.button]
      if button and button:IsValid() then
        panel[string.format(LIST_HANDLER, def.button, def.event)](panel, button)
        for _, vm in ipairs(FindAllOf('SN2CheatListViewModel') or {}) do
          if vm:IsValid() and not vm:GetFullName():find('Default__', 1, true) then
            local command = vm.ConsoleCommand:ToString()
            if (command:match('^(%S+)') or ''):lower() == def.word then
              local ids, items = {}, vm.Items
              for i = 1, items:GetArrayNum() do ids[items[i].Context:ToString()] = true end
              out[#out + 1] = { command = command, ids = ids }
            end
          end
        end
        pcall(function() system:ExecuteConsoleCommand(pc, 'HideModal', pc) end)
      end
    end
    pcall(function() panel:RemoveFromParent() end)
  end)
  if not ok then log('game lists: not read: ' .. tostring(err)) end
  GAME_LISTS = out  -- once: with none read, give uses its own lines (console.json)
  if #out > 0 then
    local counts = {}
    for _, l in ipairs(out) do
      local n = 0
      for _ in pairs(l.ids) do n = n + 1 end
      counts[#counts + 1] = l.command .. ' ' .. n
    end
    log('game lists: ' .. table.concat(counts, ', '))
  end
  return out
end

local function console_game()
  return { host = HOST_NAME, list_line = function(id, count)
    return console.list_line(game_lists(), id, count)
  end, class_of = function(name)
    local idx = asset_index()
    return idx and idx.classes[tostring(name):lower()]
  end, list = function(kind)
    if kind == 'players' then
      local out = {}
      for _, p in ipairs(players()) do
        if p.name ~= HOST_NAME then
          out[#out + 1] = { id = p.name, name = p.name, eos = EOS_BY_NAME[p.name] or '?', ping = p.ping_ms or '?' }
        end
      end
      return out
    end
    if kind == 'items' then
      local idx = asset_index()
      return idx and idx.items or {}
    end
    if kind == 'commands' then return (command_index()) end
    if kind == 'tags' then return world_tags() end
    return {}
  end }
end

local function admin_call(name, args)
  if name == 'mp' then
    if not CFG.enabled_set.player then return false, nil, console.msg(CONSOLE, 'console_off') end
    local req = { sender = { name = args.sender.name, key = args.sender.eos }, text = args.line }
    local game = console_game()
    local r = args.forwarded and console.forwarded(CONSOLE, req, game) or console.handle(CONSOLE, req, game)
    for _, run in ipairs(r.runs) do  -- what the sender spawns for themselves can be undone
      if run.player == args.sender.name then
        local kept = console.spawned(CONSOLE, args.sender.eos or args.sender.name, run.line, game)
        if kept then log('console: ' .. run.player .. ' can undo ' .. kept.name .. ' (' .. kept.class .. ')') end
      end
    end
    if r.undo then r.lines[#r.lines + 1] = remove_nearest(args.sender.name, r.undo) end
    -- Each line can stall the server for a second or so, so they go line_gap_ms apart.
    local gap = tonumber(CATALOG.line_gap_ms) or 1000
    for i, run in ipairs(r.runs) do
      ExecuteWithDelay((i - 1) * gap, function() ExecuteInGameThread(function()
        local pc = controller_named(run.player)
        if pc then run_as(pc, run.line, 'console ' .. tostring(args.sender.name) .. ' for ' .. run.player)
        else log('console: ' .. run.player .. ' gone before ' .. run.line) end
      end) end)
    end
    -- The answer goes to the sender's screen as one of the game's own notifications: a signal name
    -- shows about 40 characters, and a line sent from the cheat panel has no signal to answer in.
    -- A line that only ran shows no card unless reply_on_run is set; the game's own result is the answer.
    if #r.lines > 0 and not (r.ran and CATALOG.reply_on_run ~= true) then
      pcall(function()
        local to = notify.targets(status.live_players(to_str), HOST_NAME, { args.sender.name })
        notify.send({ find = StaticFindObject, world = function() return to[1] end, log = log, text = FText },
          to, 'info', args.line, table.concat(r.lines, '\n'), tonumber(CATALOG.reply_seconds) or 8)
      end)
    end
    return true, { lines = r.lines, runs = #r.runs, undone = r.undo ~= nil }
  end
  if name == 'ping' then
    local rows = status.players(to_str)
    local lines = {}
    for _, row in ipairs(rows) do
      if row.name ~= HOST_NAME and (args.all or row.name == args.sender.name) then
        local suffix = row.ping_ms ~= nil and (tostring(row.ping_ms) .. ' ms') or 'unknown'
        lines[#lines + 1] = row.name .. ' · ' .. suffix
      end
    end
    if #lines == 0 then return false, nil, 'ping unavailable' end
    return true, { lines = lines }
  end
  if name == 'slots' then return handlers.slots(args) end
  if name == 'time' then
    if args.value == 'frozen' or args.value == 'normal' then return admin_settings('daylight', args.value) end
    return admin_settings('time_of_day', args.value)
  end
  if name == 'weather' then return admin_settings('weather', args.value) end
  if name == 'kick' then
    return handlers.kick(args)
  end
  if name == 'console' then
    if not CFG.enabled_set.player then return false, nil, 'console is off: add player to enabled_commands' end
    return handlers.player({ player = args.sender.name, command = args.line })
  end
  if name == 'unlocks' then return handlers.unlocks(args) end
  if name == 'restart' then
    local ok = write_atomic(cpath('admin-restart-request.json'), { requested_at = os.time(), source = 'in_game' })
    return ok, ok and { requested = true } or nil, ok and nil or 'request file failed'
  end
  if name == 'restart_cancel' then
    local ok = write_atomic(cpath('admin-restart-cancel.json'), { requested_at = os.time(), source = 'in_game' })
    return ok, ok and { cancelled = true } or nil, ok and nil or 'cancel file failed'
  end
  return false, nil, 'unsupported command'
end

-- Writing to a signal that was removed meanwhile can crash the game natively.
local function ping_alive(store, ping)
  local alive = false
  pcall(function() alive = store:IsPingIDAlreadyRegistered(ping) == true end)
  return alive
end

local function admin_reply(ping_id, r)
  local store = find('UWEPingSystemComponent')
  if not store then log('admin reply: ping store not found'); return end
  if not ping_alive(store, ping_id) then log('admin reply: the signal is gone'); return end
  local ok, err = pcall(function()
    store:SetPingDisplayName(ping_id, FText(r.text))
    store:SetPingThumbnailColor(ping_id, r.ok and GREEN or RED)
  end)
  if not ok then log('admin reply failed: ' .. tostring(err)) end
end

-- After REPLY_SECONDS the signal gets back the name and colour it had before the command.
local function remember_restore(item)
  local key = guid_key(item.ping_id)
  local r = admin_restores[key]
  if r then r.at = os.time() + REPLY_SECONDS; return end
  local picked = admin_colors[key]
  admin_restores[key] = { ping = item.ping_id, name = item.old_name,
    color = picked and picked.color, at = os.time() + REPLY_SECONDS }
end

local function admin_restore_due()
  local now = os.time()
  for key, r in pairs(admin_restores) do
    if now >= r.at then
      admin_restores[key] = nil
      local store = find('UWEPingSystemComponent')
      if store and not ping_alive(store, r.ping) then
        log('admin reply over: the signal was removed meanwhile; nothing to restore')
      elseif store then
        local ok, err = pcall(function()
          if r.name then store:SetPingDisplayName(r.ping, FText(r.name)) end
          if r.color then store:SetPingThumbnailColor(r.ping, r.color) end
        end)
        log(string.format('admin reply over: name %s, colour %s%s',
          r.name and ('restored to ' .. r.name) or 'unknown, left as the answer',
          r.color and 'restored' or 'unknown, left', ok and '' or (' (failed: ' .. tostring(err) .. ')')))
      end
    end
  end
  for key, c in pairs(admin_colors) do
    if now - c.at > 30 then admin_colors[key] = nil end
  end
end

-- One queued command per call, at most one per admin_gap_s (admin_pace.lua).
local function admin_drain()
  local line = admin_pace.take(cheat_queue, os.time())
  if line then -- from the game's cheat call: the gate already checked the sender
    local ok, out, said = admin_call('mp', { sender = line.sender, line = line.text, forwarded = true })
    -- What came of it: game lines queued to run for players (each runs a moment later, line_gap_ms
    -- apart), the server's own work (undo), or only an answer (help, who, a refusal).
    local result = not ok and 'refused' or (out.runs > 0 and ('queued ' .. out.runs .. ' line(s)'))
      or (out.undone and 'undo') or 'answered'
    audited(line.sender.name, line.sender.eos, line.text, result, ok and out.lines or said)
    admin_pace.mark(cheat_queue, os.time())
  end
  local item = admin_pace.take(admin_queue, os.time())
  if item then
    local sender = item.sender
    local r = admin_signal.run(ADMIN, sender, item.text, { now = os.time, call = admin_call })
    if r and r.silent then
      if r.log then
        log(string.format('admin: ignored %s from %s (eos %s): not an admin', item.text,
          tostring(sender.name), tostring(sender.eos)))
      end
    end
    if r and not r.silent then
      log(string.format('admin command: sender=%s eos=%s command=%s result=%s %s',
        tostring(sender.name), tostring(sender.eos), item.text, r.ok and 'done' or 'refused', r.text))
      audited(sender.name, sender.eos, item.text, r.ok and 'ran' or 'refused', r.text)
      admin_reply(item.ping_id, r)
      remember_restore(item)
      admin_pace.mark(admin_queue, os.time())
    end
  end
  admin_restore_due()
end

-- RegisterHook must run on the game thread on UE4SS 1190; retried until the function has loaded.
LoopAsync(5000, function()
  if admin_hooked and color_hooked then return true end
  ExecuteInGameThread(function()
    if not admin_hooked then
      local fn = StaticFindObject(ADMIN_HOOK)
      if fn and fn:IsValid() then
        RegisterHook(ADMIN_HOOK, function(Context, PingId, NewName)
          local text, ping_id, old
          pcall(function() text = NewName:get():ToString() end)
          if type(text) ~= 'string' then return end
          if text:sub(1, #ADMIN.prefix) ~= ADMIN.prefix then
            pcall(function() admin_restores[guid_key(PingId:get())] = nil end)
            return
          end
          pcall(function() ping_id = guid_copy(PingId:get()) end)
          if not ping_id then return end
          pcall(function() old = find('UWEPingSystemComponent'):GetPingDisplayName({}, PingId:get()):ToString() end)
          if type(old) ~= 'string' or old == '' or old:sub(1, #ADMIN.prefix) == ADMIN.prefix then old = nil end
          local sender = admin_identity(Context:get())
          local entry = { sender = sender, ping_id = ping_id, text = text, old_name = old }
          local who = tostring(sender.eos or sender.name or sender.connection)
          local queued, why = admin_pace.push(admin_queue, entry, who)
          if not queued then
            log(string.format('admin: %s from %s not queued: %s (%d waiting)', text, tostring(sender.name), why,
              admin_pace.size(admin_queue)))
            local busy = why == 'sender_busy' and 'Busy: your earlier commands are still waiting'
              or 'Busy: too many commands waiting, try again in a minute'
            admin_reply(ping_id, { ok = false, text = busy })
          end
        end)
        admin_hooked = true
        log('admin signal hook registered on game thread')
      end
    end
    if not color_hooked then
      local fn = StaticFindObject(COLOR_HOOK)
      if fn and fn:IsValid() then
        -- EDIT sends the colour right after the name: that colour is the one to give back.
        RegisterHook(COLOR_HOOK, function(_, PingId, Color)
          pcall(function()
            admin_colors[guid_key(PingId:get())] = { color = color_copy(Color:get()), at = os.time() }
          end)
        end)
        color_hooked = true
        log('admin colour hook registered on game thread')
      end
    end
  end)
  return admin_hooked and color_hooked
end)

-- The game itself carries a cheat line from any client to the server through this call, and runs it
-- with no check; a client mod that shows the game's hidden cheat panel is enough to send one. The
-- game runs the line through the sender's cheat manager, so for the length of the call the sender has
-- none: it is taken off the controller before the game's code runs and put back after. An admin's
-- line is then run from here: as it is unless the console's deny list names it, or as a console line
-- when it starts with the console's word. Anyone else's is dropped and logged.
-- The line itself is only read. Writing the text in place corrupted the game's memory: three lines
-- sent this way and the host crashed in MallocBinned2.
-- The manager is only ever lent back, never made anew and never kept away: a player's ID is not
-- known for the first seconds after a join, and a manager the game is asked to make afresh
-- (EnableCheats) crashed the host on its first command.
local CHEAT_HOOK = '/Script/Subnautica2.SN2PlayerController:ServerCheat'
local cheat_hooked = false
local cheat_held = {} -- controller path -> { pc, manager } while the game's own call runs
local function controller_identity(pc)
  local name, connection
  pcall(function() name = ps_name(pc.PlayerState) end)
  pcall(function() connection = pc.NetConnection:GetFName():ToString() end)
  return { name = name or '?', eos = admin_signal.connection_id(ADMIN, connection) }
end
local function cheat_restore()
  for key, held in pairs(cheat_held) do
    pcall(function() if held.pc:IsValid() and held.manager:IsValid() then held.pc.CheatManager = held.manager end end)
    cheat_held[key] = nil
  end
end
-- True when the game's own call has no cheat manager to run the line with; false when it may have one.
-- A read that fails is "may have one": the gate never takes an unknown for safe.
local function cheat_take(pc)
  local manager
  if not pcall(function() manager = pc.CheatManager end) then return false end
  if manager == nil then return true end
  local ok, present = pcall(function() return manager:IsValid() end)
  if not ok then return false end
  if not present then return true end
  if not host_core.clear_cheats(pc) then return false end
  cheat_held[object_path(pc)] = { pc = pc, manager = manager }
  return true
end
LoopAsync(5000, function()
  if cheat_hooked then return true end
  ExecuteInGameThread(function()
    if cheat_hooked then return end
    local fn = StaticFindObject(CHEAT_HOOK)
    if not (fn and fn:IsValid()) then return end
    RegisterHook(CHEAT_HOOK, function(Context, Msg)
      cheat_restore()
      local text, pc, taken
      pcall(function() text = Msg:get():ToString() end)
      pcall(function() pc = Context:get(); taken = cheat_take(pc) end)
      ExecuteInGameThread(cheat_restore) -- also after the call returns, below; this is the net under it
      local sender = controller_identity(pc)
      if not taken then
        -- The game's own code runs this line: nothing here can call it back. It is said loudly, and a
        -- sender who is not an admin is removed (console.json: on_gate_failure), so it happens once.
        log(string.format('cheat gate: COULD NOT STOP a line from %s (eos %s): %s', sender.name,
          tostring(sender.eos), tostring(text)))
        audited(sender.name, sender.eos, text, 'run by the game: the gate could not stop it')
        if CATALOG.on_gate_failure == 'kick' and not admin_signal.authorized(ADMIN.admins, sender) then
          pcall(handlers.kick, { player = sender.name })
          log('cheat gate: removed ' .. sender.name .. ' after a line that could not be stopped')
        end
        return
      end
      if type(text) ~= 'string' or text == '' then return end
      local moderator = not admin_signal.authorized(ADMIN.admins, sender) and admin_signal.moderator_may(
        ADMIN.moderators or {}, sender, text, CATALOG.signal_word, CATALOG.moderator_commands)
      if not (moderator or admin_signal.authorized(ADMIN.admins, sender)) then
        log(string.format('cheat gate: dropped %s from %s (eos %s): not an admin', text, sender.name,
          tostring(sender.eos)))
        audited(sender.name, sender.eos, text, 'refused: not an admin')
        return
      end
      if admin_pace.repeated(cheat_queue, sender.eos or sender.name, text, os.time()) then
        log(string.format('cheat gate: %s from admin %s: dropped, the same line arrived just before', text,
          sender.name))
        audited(sender.name, sender.eos, text, 'dropped: the same line just before')
        return
      end
      -- It waits its turn in the same paced queue as the signal commands.
      local queued, why = admin_pace.push(cheat_queue, { sender = sender, text = text, forwarded = true },
        sender.eos or sender.name)
      log(string.format('cheat gate: %s from %s %s: %s', text, moderator and 'moderator' or 'admin', sender.name,
        queued and 'queued' or why))
    end, cheat_restore)
    cheat_hooked = true
    _G.SN2_CHEAT_GATE = true -- main.lua makes no Host call until both gates are in place
    log('cheat gate registered on ' .. CHEAT_HOOK)
  end)
  return cheat_hooked
end)

-- The game's ExecuteForAll does not use the call above: the sender's game asks the host to pass a
-- message on a cheat channel to the other players' games, and each of those runs the command as its
-- own player. console.relay decides; a message that may not pass has its channel changed to one
-- nobody listens on (console.json: blocked_channel). The channel is a plain name, not text storage.
local RELAY_HOOK = '/Script/UWEGameplayMessageRuntime.UWEGameplayMessageRouterComponent:ForwardMessageToServerInternal'
local relay_hooked = false
LoopAsync(5000, function()
  if relay_hooked then return true end
  ExecuteInGameThread(function()
    if relay_hooked then return end
    local fn = StaticFindObject(RELAY_HOOK)
    if not (fn and fn:IsValid()) then return end
    RegisterHook(RELAY_HOOK, function(Context, _, Channel, _, MessageString)
      local channel, text
      pcall(function() channel = Channel:get().TagName:ToString() end)
      pcall(function() text = MessageString:get():ToString() end)
      if not channel then return end
      local sender = admin_identity(Context:get())
      local pass, why = console.relay(CONSOLE, channel, text, admin_signal.authorized(ADMIN.admins, sender))
      if pass then return end
      local now
      pcall(function() Channel:get().TagName = FName(CATALOG.blocked_channel) end)
      pcall(function() now = Channel:get().TagName:ToString() end)
      local stopped = now == CATALOG.blocked_channel
      log(string.format('cheat gate: %s %s on %s from %s (eos %s): %s',
        stopped and 'dropped' or 'COULD NOT STOP', tostring(text), channel, sender.name,
        tostring(sender.eos), tostring(why)))
      -- As with ServerCheat: a line that went through anyway removes a sender who is not an admin.
      if not stopped and CATALOG.on_gate_failure == 'kick' and not admin_signal.authorized(ADMIN.admins, sender) then
        pcall(handlers.kick, { player = sender.name })
        log('cheat gate: removed ' .. sender.name .. ' after a relay that could not be stopped')
      end
    end)
    relay_hooked = true
    _G.SN2_RELAY_GATE = true
    log('cheat gate registered on ' .. RELAY_HOOK)
  end)
  return relay_hooked
end)

-- Empty-server policy (idle.lua): FreezeTime with nobody in, UnfreezeTime on a join, and an
-- optional stop request that the join watcher carries out.
-- IDLE_MAX_FPS: the frame cap while nobody is in (0 = off), set IDLE_SLOW_MINUTES after the last
-- player leaves and lifted to SERVER_MAX_FPS when a player logs in.
local IDLE_FPS = idle.seconds(os.getenv('SN2_IDLE_MAX_FPS'), 1)
local ACTIVE_FPS = idle.seconds(os.getenv('SN2_SERVER_MAX_FPS'), 1) or 60
local IDLE = idle.new({
  freeze_s = idle.seconds(os.getenv('SN2_IDLE_FREEZE_MINUTES') or '10', 60),
  stop_s = idle.seconds(os.getenv('SN2_IDLE_STOP_HOURS'), 3600),
  slow_s = IDLE_FPS and (idle.seconds(os.getenv('SN2_IDLE_SLOW_MINUTES'), 60) or 120),
})
-- Runs an idle action's command as the host; one that is not sent is undone, to be tried next tick.
local function idle_run(act, host_name, line, why)
  local host = controller_named(host_name)
  if not host then idle.undo(IDLE, act); return end
  run_as(host, line, host_name .. ' (' .. why .. ')', function(sent)
    if not sent then idle.undo(IDLE, act) end
  end, true)
end
local function idle_fps(act, host_name)
  local fps = act == 'slow' and IDLE_FPS or ACTIVE_FPS
  log('idle: ' .. (act == 'slow' and 'nobody in' or 'a player is in') .. '; frame cap ' .. fps)
  idle_run(act, host_name, 't.MaxFPS ' .. fps, 'idle frame cap')
end
-- A login seen in the game log lifts the cap at once; the roster follows some seconds later.
local function idle_wake()
  for _, act in ipairs(idle.wake(IDLE)) do idle_fps(act, HOST_NAME) end
end
local function idle_tick(st)
  if st.state ~= 'up' then return end
  local joiners = 0
  for _, p in ipairs(st.players or {}) do
    if p.name ~= st.host_name then joiners = joiners + 1 end
  end
  if state.daylight_frozen ~= nil then
    idle.hold(IDLE, state.daylight_frozen)
    state.daylight_frozen = nil
  end
  for _, act in ipairs(idle.tick(IDLE, joiners, os.time())) do
    if act == 'slow' or act == 'fast' then
      idle_fps(act, st.host_name)
    elseif act == 'freeze' then
      log('idle: nobody in for the freeze time; FreezeTime as the host')
      idle_run(act, st.host_name, 'FreezeTime', 'idle freeze')
    elseif act == 'unfreeze' then
      log('idle: a player joined; UnfreezeTime as the host')
      idle_run(act, st.host_name, 'UnfreezeTime', 'idle unfreeze')
    elseif act == 'stop' then
      log('idle: nobody in for IDLE_STOP_HOURS; asking the container to stop the game')
      write_atomic(cpath('idle-stop-request.json'), { ts = os.time(), reason = 'idle_stop_hours' })
    end
  end
end

-- Saving (save_policy.lua): with SAVE_EVERY_MINUTES set, the game's own 2-minute autosave is
-- switched off and the host saves every N minutes and once after each batch of leavers.
local SAVES = save_policy.new({ every_s = idle.seconds(os.getenv('SN2_SAVE_EVERY_MINUTES') or '0', 60) })
-- SAVE_NOTICE=true: each save the host asks for shows the players a short game notification.
local SAVE_NOTICE = os.getenv('SN2_SAVE_NOTICE') == 'true'
local GAME_LOG = os.getenv('SN2_GAME_LOG_WIN')
local game_log_pos = nil
-- autosave_completed lines the game log gained since the last call; complete lines only, and none
-- from before this mod started reading. A new, shorter log (a game restart) is read from its start.
local function new_autosaves()
  if not GAME_LOG then return 0 end
  local f = io.open(GAME_LOG, 'rb')
  if not f then return 0 end
  local size = f:seek('end') or 0
  if game_log_pos == nil then game_log_pos = size; f:close(); return 0 end
  if size < game_log_pos then game_log_pos = 0 end
  local n = 0
  if size > game_log_pos then
    local from = math.max(game_log_pos, size - 1048576)
    f:seek('set', from)
    local complete = (f:read(size - from) or ''):match('^(.*\n)') or ''
    for _ in complete:gmatch('autosave_completed') do n = n + 1 end
    game_log_pos = from + #complete
  end
  f:close()
  return n
end
-- Nine in ten lines of the game log were LogAbilitySystem's with two Tadpoles' solar chargers on, and
-- the log has a line limit (launch-headless.sh): that category keeps its errors only, once hosted.
local log_quieted = false
local function quiet_log(st)
  if log_quieted or st.state ~= 'up' then return end
  local host = controller_named(st.host_name)
  if not host then return end
  run_as(host, 'log LogAbilitySystem Error', st.host_name .. ' (game log)', function(sent) log_quieted = sent end, true)
end
local function save_tick(st)
  local names = {}
  for _, p in ipairs(st.players or {}) do
    if p.name and p.name ~= st.host_name then names[#names + 1] = p.name end
  end
  for _, act in ipairs(save_policy.tick(SAVES, os.time(), st.state == 'up', names, new_autosaves())) do
    if act == 'autosave_off' then
      local host = controller_named(st.host_name)
      if host then
        log('saves: the game autosaved; ToggleAutoSave as the host, the host saves on its own schedule')
        run_as(host, 'ToggleAutoSave', st.host_name .. ' (autosave off)', nil, true)
      end
    elseif act == 'save' then
      local ok, _, err = handlers.save()
      if not ok then log('saves: scheduled save not requested: ' .. tostring(err))
      elseif SAVE_NOTICE then
        local sent, why = pcall(function()
          local to = notify.targets(status.live_players(to_str), HOST_NAME)
          notify.send({ find = StaticFindObject, world = function() return to[1] end, log = log, text = FText },
            to, 'info', 'Saving the world', '', 3)
        end)
        if not sent then log('saves: save notice not sent: ' .. tostring(why)) end
      end
    end
  end
end

-- The replay ledger survives a game restart; 1024 nonces outlast the 120 s acceptance window.
local NONCE_LEDGER = cpath('receipts', 'nonces.txt')
local remembered = {}
for id in (read_file(NONCE_LEDGER) or ''):gmatch('[0-9a-f]+') do remembered[#remembered + 1] = id end
while #remembered > 1024 do table.remove(remembered, 1) end
local seen = protocol.new_seen(remembered, os.time())
local function remember_nonce(id)
  remembered[#remembered + 1] = id
  while #remembered > 1024 do table.remove(remembered, 1) end
  local f = io.open(NONCE_LEDGER, 'wb')
  if f then f:write(table.concat(remembered, '\n') .. '\n'); f:close() end
end

local function list_inbox()
  local names = {}
  local p = io.popen('cmd /c dir /b "' .. cpath('inbox') .. '\\*.json" 2>nul')
  if not p then return names end
  for line in p:lines() do
    line = line:gsub('%s+$', '')
    if line:match('^[0-9a-f]+%.json$') then names[#names + 1] = line end
  end
  p:close()
  return names
end

-- The requests to answer. The client writes each request's file name into .pending; the file is
-- taken by a rename, so a name written while this runs lands in a new .pending for the next poll.
-- Nothing here starts a process: under Wine each `cmd /c dir` took about half a second and the game
-- waited for it. A .pending with no names in it (the mod's own, after a crash) means list the folder.
local function pending_names()
  local pending, taken = cpath('inbox', '.pending'), cpath('inbox', '.pending.taken')
  os.remove(taken)
  if not os.rename(pending, taken) then return nil end
  local raw = read_file(taken) or ''
  os.remove(taken)
  local names, seen_names = {}, {}
  for line in raw:gmatch('[^\r\n]+') do
    if line:match('^[0-9a-f]+%.json$') and not seen_names[line] then
      seen_names[line] = true; names[#names + 1] = line
    end
  end
  if #names == 0 then return list_inbox() end
  return names
end

local inflight = {} -- nonces whose handler is queued on the game thread, answer not yet written
-- Answers in the outbox, oldest first: those left by an earlier run, listed once here, then each new one.
local answered = {}
do
  local p = io.popen('cmd /c dir /b /od "' .. cpath('outbox') .. '\\*.json" 2>nul')
  if p then
    for line in p:lines() do answered[#answered + 1] = (line:gsub('%s+$', '')) end
    p:close()
  end
end
local function process_inbox()
  local names = pending_names()
  if not names then return end
  for _, name in ipairs(names) do
    local path = cpath('inbox', name)
    -- A folder or a missing file cannot be read; only the container's own user can write the inbox.
    local raw = read_file(path)
    local is_regular = raw ~= nil
    os.remove(path)
    local id = name:gsub('%.json$', '')
    local result
    if not is_regular then
      result = answer(id, false, nil, 'non_regular_file')
    elseif not raw or #raw > protocol.MAX_BYTES then
      result = answer(id, false, nil, 'unreadable_or_too_large')
    elseif not protocol.valid_utf8(raw) then
      result = answer(id, false, nil, 'invalid_utf8')
    else
      local ok, msg = pcall(json.decode, raw)
      if not ok then
        result = answer(id, false, nil, 'bad_json')
      else
        local cmd, args = protocol.validate(msg, name, os.time(), CFG.enabled_set, seen)
        if not cmd then
          result = answer(id, false, nil, args)
        else
          remember_nonce(id)
          -- A UFunction called from this loop fails, so the handler runs on the game thread.
          inflight[id] = true
          ExecuteInGameThread(function()
            local hok, ret, data, err = pcall(handlers[cmd], args)
            local r
            if not hok then
              r = answer(id, false, nil, 'handler_error:' .. tostring(ret))
            else
              r = answer(id, ret, data, err)
            end
            local wok, werr = pcall(function()
              if protocol.valid_nonce(id) then write_atomic(cpath('outbox', name), r) end
            end)
            inflight[id] = nil
            if not wok then log('answer for ' .. cmd .. ' not written: ' .. tostring(werr)) end
          end)
        end
      end
    end
    if result and not inflight[id] and protocol.valid_nonce(id) then
      write_atomic(cpath('outbox', name), result)
    end
    -- A ceiling for answers whose client died before reading them: the oldest go first.
    answered[#answered + 1] = name
    while #answered > 128 do os.remove(cpath('outbox', table.remove(answered, 1))) end
  end
end

-- After a crash: drop the mod's unpublished temp files and answer whatever is still in the inbox.
os.execute('cmd /c del /q "' .. cpath('tmp', 'mod-*.json') .. '" 2>nul')
if #list_inbox() > 0 then
  local f = io.open(cpath('inbox', '.pending'), 'wb'); if f then f:close() end
end

-- Launch-cinematic join hold (cinematic_hold.lua): while Gamestate.LifepodAscending is set in the
-- game log, the limit is the players already in.
local hold = require('cinematic_hold')
local LIFEPOD_JOIN_HOLD = (os.getenv('SN2_LIFEPOD_JOIN_HOLD') or 'true') ~= 'false'
local HOLD = hold.new({ max_hold_s = tonumber(os.getenv('SN2_LIFEPOD_HOLD_MAX_SECS') or '') })
local HOLD_LOG = os.getenv('SN2_GAME_LOG_WIN') or '..\\..\\Saved\\Logs\\Subnautica2.log'
local hold_pos, hold_buf = nil, ''
local function world_limit(cap)
  local sub, gm, gs = find('UWEOnlineSessionSubsystem'), find('BP_ClientLobbyGameMode_C'), find('GameSession')
  set_limits(sub, gm, cap)
  local back
  if gs then
    pcall(function() gs.MaxPlayers = cap end)
    pcall(function() back = gs.MaxPlayers end)
  end
  return back
end
local cached_players
local function hold_act(acts)
  for _, a in ipairs(acts) do
    if a[1] == 'close' then
      local n = hold.hold_limit(#cached_players())
      log(string.format('join hold: %s; joins held, limit %d (world MaxPlayers=%s)',
        a[2], n, tostring(world_limit(n))))
    else
      local cap = CFG.host.max_players
      log(string.format('join hold: %s at %s UTC; joins proceed, limit %d (world MaxPlayers=%s)',
        a[2], os.date('!%H:%M:%S'), cap, tostring(world_limit(cap))))
    end
  end
end
local hold_log_said, poll_said = nil, {}
local roster_rows = {}
local function refresh_roster()
  local live = status.live_players(to_str)
  local paths, rows, controllers = {}, {}, {}
  for _, p in ipairs(live) do
    paths[#paths + 1] = p.path
    rows[#rows + 1] = { name = p.name, ping_ms = p.ping_ms }
  end
  local ok, all = pcall(FindAllOf, 'PlayerController')
  if ok and all then
    for _, pc in ipairs(all) do
      if valid(pc) then
        local name, path
        pcall(function() name = ps_name(pc.PlayerState); path = object_path(pc) end)
        if name and path then controllers[name] = path end
      end
    end
  end
  roster_rows = rows
  host_core.set_controller_cache(controllers)
  return paths
end
cached_players = function() return roster_rows end
local function hold_poll()
  local f, why = io.open(HOLD_LOG, 'rb')
  if not f then
    ADMIN.ids = {} -- no log, no way to know who is on which connection
    if hold_log_said ~= tostring(why) then
      hold_log_said = tostring(why)
      log('join hold: cannot read the game log ' .. HOLD_LOG .. ' (' .. tostring(why) ..
        '); holds and live unlock sharing are off until it opens')
    end
    return
  end
  if hold_log_said then log('join hold: the game log opened again'); hold_log_said = nil end
  local size = f:seek('end')
  if not hold_pos or size < hold_pos then hold_pos = size; ADMIN.ids = {} end -- start at the end; a new log restarts
  f:seek('set', hold_pos)
  local chunk = f:read('a') or ''
  f:close()
  hold_pos = hold_pos + #chunk
  local lines
  lines, hold_buf = hold.split_new(hold_buf, chunk)
  for _, l in ipairs(lines) do
    admin_signal.note_connection(ADMIN, l)
    local player, id = admin_signal.login_label(l)
    if player then -- the id is the value ADMINS takes
      log('player ' .. player .. ' eos=' .. id); EOS_BY_NAME[player] = id; idle_wake()
    end
    if LIFEPOD_JOIN_HOLD then hold_act(hold.line(HOLD, l, os.time())) end
    if UNLOCK_REPLAY_ENABLED then pcall(unlock_line, l) end
  end
  if LIFEPOD_JOIN_HOLD then hold_act(hold.tick(HOLD, os.time())) end
end
local function said_once(what, err)
  local key = what .. '\0' .. tostring(err)
  if not poll_said[key] then poll_said[key] = true; log(what .. ' error: ' .. tostring(err)) end
end
local no_controller_said = {}
local banned_seen = {}
local function hosted_replay()
  local ok, err = pcall(function()
    ADMIN.admins = admin_signal.admin_set(os.getenv('SN2_ADMINS') or '', read_file(cpath('admins.txt')))
    ADMIN.moderators = admin_signal.admin_set('', read_file(cpath('moderators.txt')))
    access.tick(banned_seen, access.names(read_file(cpath('bans.txt'))), cached_players(), HOST_NAME,
      function(name)
        local ran, _, why = handlers.player({ player = HOST_NAME, command = 'KickPlayer ' .. name })
        return ran, why
      end, log)
    local named = player_names()
    local reachable = {}
    for _, n in ipairs(named) do reachable[n] = true end
    for _, p in ipairs(cached_players()) do
      if p.name ~= HOST_NAME and not reachable[p.name] and not no_controller_said[p.name] then
        no_controller_said[p.name] = true
        log('unlocks: player ' .. tostring(p.name) .. ' is listed but has no controller by that name; no replay')
      end
    end
    if UNLOCK_REPLAY_ENABLED then unlocks.joins(UNLOCKS, UNLOCK_GAME, named, HOST_NAME) end
  end)
  if not ok then said_once('join replay', err) end
end
local HOSTED_GATE = hosted_poll_gate.new({
  safety_s = 60,
  now = os.time,
  valid = valid,
  find = function(path)
    local o
    pcall(function() o = StaticFindObject(path) end)
    return o
  end,
  hold = function()
    local ok, err = pcall(hold_poll)
    if not ok then said_once('join hold', err) end
  end,
  refresh = refresh_roster,
  replay = hosted_replay,
})
local function hosted_poll() hosted_poll_gate.tick(HOSTED_GATE) end

math.randomseed(os.time())
log('loaded; control dir ' .. DIR)
LoopAsync(CFG.poll_ms, function()
  local ok, err = pcall(function()
    ExecuteInGameThread(admin_drain)
    local notice_raw = read_file(cpath('notify-request.json'))
    if notice_raw then
      os.remove(cpath('notify-request.json'))
      local notice = json.decode(notice_raw)
      ExecuteInGameThread(function()
        local ok, err = pcall(function()
          local notice_players, names = notify.targets(status.live_players(to_str), HOST_NAME, notice.players)
          local game = { find = StaticFindObject, world = function() return notice_players[1] end,
            log = log, text = FText }
          notify.send(game, notice_players, notice.kind == 'warning' and 'warning' or 'info',
            notice.header or notice.text, notice.text, notice.duration)
          for _, name in ipairs(names) do
            local controller = controller_named(name)
            if controller then
              pcall(function() controller:ClientMessage(notice.header or notice.text, FName('None'), 0.0) end)
            end
          end
        end)
        if not ok then log('notification callback failed: ' .. tostring(err)) end
      end)
    end
    if _G.SN2_HOSTED then
      ExecuteInGameThread(function()
        -- Built before anyone joins, so the first join pays nothing.
        if UNLOCK_REPLAY_ENABLED and not state.asset_index_primed then
          state.asset_index_primed = true
          asset_index()
        end
        hosted_poll()
      end)
    end
    write_atomic(cpath('readiness.json'), { ts = os.time(), hosted = _G.SN2_HOSTED == true,
      armed = read_file(cpath('HOST_ARMED')) ~= nil })
    process_inbox()
  end)
  if not ok then log('loop error: ' .. tostring(err)) end
  return false
end)

-- status.json, read by the Discord card, the viewer status line and the map card.
local STATUS_MS = 30000
-- The world clock: UWESkyActor answers a fraction of the day, the engine's actors answer hours.
local CLOCK_CLASSES = {
  { cls = 'UWESkyActor', unit = 'fraction' },
  { cls = 'SunMoonDaySequenceActor', unit = 'hours' },
  { cls = 'DaySequenceActor', unit = 'hours' },
  { cls = 'BaseDaySequenceActor', unit = 'hours' },
}
local clock_said = false
local clock_source_said = false
local function clock_value(a)
  local t
  pcall(function() t = a:GetTimeOfDay() end)
  if type(t) ~= 'number' then pcall(function() t = a.TimeOfDay end) end
  if type(t) ~= 'number' or t ~= t or t == math.huge or t == -math.huge then return nil end
  return t
end
local function time_of_day()
  local t, from, unit
  for _, c in ipairs(CLOCK_CLASSES) do
    pcall(function()
      local a = status.first(c.cls)
      if a then t = clock_value(a); from = c.cls; unit = c.unit end
    end)
    if t then break end
  end
  if not t then
    pcall(function()
      local s = status.first('DaySequenceSubsystem')
      if s then
        local a = s:GetDaySequenceActor(true) -- GetDaySequenceActor(bool bFindFallbackOnNull)
        if valid(a) then t = clock_value(a); from = 'DaySequenceSubsystem'; unit = 'hours' end
      end
    end)
  end
  if t and not clock_source_said then
    clock_source_said = true
    log('time of day: read off ' .. from .. ' (' .. unit .. ')')
  end
  if t then
    local frac = unit == 'fraction' and t or (t / 24)
    frac = frac - math.floor(frac)
    local minutes = math.floor(frac * 24 * 60 + 0.5) % (24 * 60)
    return string.format('%02d:%02d', minutes // 60, minutes % 60), math.floor(frac * 1000 + 0.5) / 1000
  end
  -- No clock: log once which loaded classes are named like one (names only, nothing called).
  if not clock_said and _G.SN2_HOSTED then
    clock_said = true
    local names, named, n = {}, {}, 0
    pcall(function()
      ForEachUObject(function(o)
        local cn
        pcall(function() cn = o:GetClass():GetFName():ToString() end)
        if cn and not named[cn] and not cn:match('Texture') and not cn:match('Material') and not cn:match('Volume')
          and (cn:match('[Dd]ay') or cn:match('[Tt]ime[Oo]f') or cn:match('[Ww]eather') or cn:match('[Cc]lock')
            or cn:match('[Ss]ky') or cn:match('[Ss]un[A-Z_]') or cn:match('[Nn]ight')) then
          named[cn] = true; n = n + 1
          if n <= 60 then names[#names + 1] = cn end
        end
      end)
    end)
    local tried = {}
    for _, c in ipairs(CLOCK_CLASSES) do tried[#tried + 1] = c.cls end
    log('time of day: no clock actor under ' .. table.concat(tried, ', ') .. '; ' .. n
      .. ' loaded classes named like one: ' .. table.concat(names, ', '))
  end
  return nil
end
_G.SN2_TIME_OF_DAY = time_of_day -- read by tests/lua/host_behaviour_spec.lua

-- The current weather and the loaded weather types, which are what SetCurrentWeather takes.
local function object_name(o)
  local n
  pcall(function() n = o:GetFName():ToString() end)
  if type(n) ~= 'string' or n == '' then pcall(function() n = to_str(o.Name) end) end
  return type(n) == 'string' and n ~= '' and n or nil
end
local weather_paths_said = false
local WEATHER_TYPES_KEEP_S = 600  -- the weather types are the game's data: they change with the map
local function weather()
  local current, types = nil, {}
  pcall(function()
    local sync = status.first('UWEWeatherSyncComponent')
    if sync then
      local w = sync:GetCurrentWeather()
      if valid(w) then current = object_name(w) end
    end
  end)
  local paths = {}
  pcall(function()
    local named = {}
    for _, t in ipairs(status.all('UWEWeatherTypeBase', WEATHER_TYPES_KEEP_S)) do
      local n = object_name(t)
      if n and not named[n] and not n:match('^Default__') then
        named[n] = true; types[#types + 1] = n
        pcall(function() paths[n] = t:GetFullName() end)
      end
    end
  end)
  table.sort(types)
  if #types > 0 and not weather_paths_said then
    weather_paths_said = true
    local parts = {}
    for _, n in ipairs(types) do parts[#parts + 1] = n .. '=' .. tostring(paths[n]) end
    log('weather types: ' .. table.concat(parts, '; '))
  end
  return current, types
end
_G.SN2_WEATHER = weather -- read by tests/lua/host_behaviour_spec.lua

-- The console's weather commands moved nothing; the sync component's SetCurrentWeather does.
-- Called on the game thread already.
set_weather = function(name)
  local ok, err = pcall(function()
    local sync = status.first('UWEWeatherSyncComponent')
    if not sync then error('no weather sync component', 0) end
    local target
    for _, t in ipairs(status.all('UWEWeatherTypeBase', WEATHER_TYPES_KEEP_S)) do
      if object_name(t) == name then target = t; break end
    end
    if not target then error('no loaded weather type named ' .. name, 0) end
    sync:SetCurrentWeather(target)
  end)
  log('weather ' .. name .. (ok and ' set through the sync component' or (': ' .. tostring(err))))
  if ok then return true end
  return false, tostring(err)
end
_G.SN2_SET_WEATHER = set_weather -- read by tests/lua/host_behaviour_spec.lua

-- The per-key settings block, judged against the latest submission; only a status write
-- (which passes `now`) marks `verified_at`.
settings_block = function(tod, wx, now)
  local s = state.settings
  if not s then return nil end
  local obs = { time_of_day = tod, daylight = IDLE.frozen and 'frozen' or 'normal', weather = wx }
  return settings.status_block(s.plan, s.track, obs, now)
end
settings_readback = function() return time_of_day(), (weather()) end
local function current_map()
  local m
  pcall(function() m = to_str(status.first('World'):GetFName()) end)
  return m
end

-- Private voice-range signals in the game's saved signal store, visible to one listener only.
local VOICE_WARN = (os.getenv('SN2_VOICE_WARN') or 'true') ~= 'false'
local VOICE = voice_range.new({
  range_m = tonumber(os.getenv('SN2_VOICE_RANGE_M') or '') or voice_range.DEFAULT_RANGE_M,
  host = HOST_NAME,
})
local voice_ping_error
local function ping_store()
  local component = saved_ping_store()
  if not component then return nil end
  local store = {}
  function store.add(_, listener, target, label, pos, color)
    local pawn = target.player and target.player.PawnPrivate or nil
    if not valid(pawn) then return nil end
    local id, err = add_location_ping(component, label,
      { X = pos.x, Y = pos.y, Z = pos.z }, pawn, color)
    if not id then
      if voice_ping_error ~= tostring(err) then
        voice_ping_error = tostring(err)
        log('voice range: signal add failed: ' .. voice_ping_error)
      end
      return nil
    end
    component:SetDefaultPingVisibility(id, false)
    component:SetPingVisibilityForPlayer(listener.player, id, true)
    return id
  end
  function store.move(_, id, pos)
    local ok, err = pcall(function()
      component:SetPingLocation(id, { X = pos.x, Y = pos.y, Z = pos.z })
    end)
    if not ok and voice_ping_error ~= tostring(err) then
      voice_ping_error = tostring(err); log('voice range: signal move failed: ' .. voice_ping_error)
    end
  end
  function store.remove(_, id)
    local ok, err = pcall(function() component:RemovePing(id) end)
    if not ok and voice_ping_error ~= tostring(err) then
      voice_ping_error = tostring(err); log('voice range: signal removal failed: ' .. voice_ping_error)
    end
  end
  return store
end

pcall(function()
  NotifyOnNewObject('/Script/Engine.PlayerState', function()
    hosted_poll_gate.mark_dirty(HOSTED_GATE)
    status.invalidate()
  end)
end)
-- Hotbar slots (toolbar.lua). The count is set through the game's SetNumSlots, found along the
-- toolbar's class chain and called through the function object: a call by name fails on this build.
local TOOLBAR_SLOTS = tonumber(os.getenv('SN2_TOOLBAR_SLOTS') or '')
local toolbar_said = {}
local function call_on(obj, name, ...)
  local cls = obj:GetClass()
  while valid(cls) do
    local fn = StaticFindObject(cls:GetFullName():match('%S+$') .. ':' .. name)
    if valid(fn) then return obj:CallFunction(fn, ...) end
    cls = cls:GetSuperStruct()
  end
  error('no ' .. name)
end
local TOOLBAR_GAME = {
  read = function(pawn)
    local ok, nums = pcall(function()
      local tb = pawn.ToolbarComponent
      return { base = tb.UWEBaseNumToolbarSlots, now = tb.NumSlots, cap = pawn.SN2PlayerMaxToolbarSize }
    end)
    return ok and nums or nil
  end,
  set_cap = function(pawn, n) pawn.SN2PlayerMaxToolbarSize = n end,
  set_count = function(pawn, n) call_on(pawn.ToolbarComponent, 'SetNumSlots', n) end,
}
local function toolbar_slots(live)
  for _, p in ipairs(live) do
    local pawn
    if p.name ~= HOST_NAME then pcall(function() pawn = p.player.PawnPrivate end) end
    if valid(pawn) then
      local ok, set = pcall(toolbar.apply, TOOLBAR_SLOTS, pawn, TOOLBAR_GAME)
      local said
      if not ok then said = 'failed: ' .. tostring(set) elseif set then said = 'set to ' .. set end
      if said and toolbar_said[p.name] ~= said then
        toolbar_said[p.name] = said
        log('hotbar slots for ' .. tostring(p.name) .. ': ' .. said)
      end
    end
  end
end
-- One reading of where everyone is every 2 s serves the voice range check, the map's trail
-- (trail.lua), which the status write takes in a batch, and the hotbar slots. None on, no reading.
local TRAIL = (os.getenv('SN2_WEB_MAP') or 'false') == 'true' and trail.new() or nil
if VOICE_WARN or TRAIL or TOOLBAR_SLOTS then
  LoopAsync(2000, function()
    ExecuteInGameThread(function()
      local ok, err = pcall(function()
        local live = status.live_players(to_str, current_map())
        if TRAIL then trail.add(TRAIL, live, HOST_NAME) end
        if TOOLBAR_SLOTS then toolbar_slots(live) end
        if VOICE_WARN then
          local store = ping_store()
          if store then voice_range.update(VOICE, live, store) end
        end
      end)
      if not ok then log('player reading error: ' .. tostring(err)) end
    end)
    return false
  end)
end
if not VOICE_WARN then log('voice range warnings are off') end
LoopAsync(STATUS_MS, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(function()
      if _G.SN2_CHECK_HOST_BODY then _G.SN2_CHECK_HOST_BODY() end
      local map = current_map()
      local tod, frac = time_of_day()
      local wx, wxt = weather()
      local st = status.build({
        state = (_G.SN2_HOSTED and map and map:find('Main')) and 'up' or 'lobby',
        map = map,
        branch = os.getenv('SN2_STEAM_BRANCH') or 'unknown',
        save = state.save or os.getenv('SN2_SAVE_NAME') or 'newest',
        player_slots = state.player_slots or tonumber(os.getenv('SN2_PLAYER_SLOTS') or '') or 4,
        host_name = HOST_NAME,
        time_of_day = tod, day_fraction = frac,
        weather = wx, weather_types = wxt,
      }, to_str)
      idle_tick(st)
      quiet_log(st)
      save_tick(st)
      st.clock_frozen = IDLE.frozen
      if HOLD.held then st.join_hold = hold.NOTICE end
      if state.friend_code then st.sonar_code = state.friend_code end
      if _G.SN2_HOSTED and not state.settings_loaded then
        state.settings_loaded = true
        pcall(apply_settings, 'armed')
      end
      st.settings = settings_block(tod, wx, os.date('!%Y-%m-%dT%H:%M:%SZ'))
      st.unlocks = unlocks.snapshot(UNLOCKS)
      if TRAIL then st.visited, st.visited_cell_m = trail.take(TRAIL), trail.CELL_M end
      local tags = world_tags()
      if tags then
        st.cheats = {}
        for _, t in ipairs(tags) do st.cheats[#st.cheats + 1] = t.name end
      end
      write_atomic(cpath('status.json'), st)
    end)
    if not ok then log('status error: ' .. tostring(err)) end
  end)
  return false
end)
