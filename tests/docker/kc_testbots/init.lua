-- Simulační mod (jen testy). Aktivní, pokud existuje <svět>/kc/testmode.
-- Hráči "Bot*" se náhodně procházejí po terénu rychlostí chůze (generují nové oblasti a přenos bloků jako skuteční hráči)
-- a mod zapisuje percentily délky kroku serveru do <svět>/kc/simstats.json.
local wp = core.get_worldpath()
local f = io.open(wp .. "/kc/testmode", "r")
if not f then return end
f:close()
local rng = PcgRandom(os.time())
local bots = {}
local steps, acc, last = {}, 0, core.get_us_time()
local SPEED = 4.3

local function surface(x, z, y0)
  for y = (y0 or 60) + 12, (y0 or 60) - 30, -1 do
    local n = core.get_node_or_nil({x = x, y = y, z = z})
    if not n then return nil end
    local d = core.registered_nodes[n.name]
    if d and d.walkable then return y + 1 end
  end
end

core.register_on_joinplayer(function(p)
  local name = p:get_player_name()
  if not name:find("^Bot") then return end
  local a = rng:next(0, 628) / 100
  local r = rng:next(40, 400)
  bots[name] = {ang = rng:next(0, 628) / 100, tx = math.cos(a) * r, tz = math.sin(a) * r, y = 30}
  core.after(2, function()
    local pl = core.get_player_by_name(name)
    if pl then pl:set_pos({x = bots[name].tx, y = 100, z = bots[name].tz}) end
  end)
end)
core.register_on_leaveplayer(function(p) bots[p:get_player_name()] = nil end)

local tick = 0
core.register_globalstep(function(dt)
  local now = core.get_us_time()
  steps[#steps + 1] = (now - last) / 1000; last = now
  tick = tick + dt
  for name, b in pairs(bots) do
    local p = core.get_player_by_name(name)
    local zone = p and kc_games and kc_games.in_zone and kc_games.in_zone(p:get_pos())
    if p and not zone then
      if rng:next(1, 100) <= 3 then b.ang = b.ang + (rng:next(-100, 100) / 100) end
      b.tx = b.tx + math.cos(b.ang) * SPEED * dt
      b.tz = b.tz + math.sin(b.ang) * SPEED * dt
      local y = surface(math.floor(b.tx), math.floor(b.tz), math.floor(b.y))
      if y then b.y = y end
      p:set_pos({x = b.tx, y = b.y + 0.2, z = b.tz})
      if not (core.settings:get_bool('kc_test_mortal', false)) then p:set_hp(20) end
    end
  end
  if tick >= 5 then
    tick = 0
    local s = {}
    for i, v in ipairs(steps) do s[i] = v end
    table.sort(s)
    local n = #s
    local out = {n = n, max = s[n] or 0, p95 = s[math.max(1, math.floor(n * 0.95))] or 0, p50 = s[math.max(1, math.floor(n * 0.5))] or 0, players = #core.get_connected_players()}
    local w = io.open(wp .. "/kc/simstats.json", "w")
    if w then w:write(core.write_json(out)); w:close() end
    steps = {}
  end
end)
core.log("action", "[kc_testbots] aktivní")
if core.settings:get_bool("kc_test_activity", false) then dofile(core.get_modpath("kc_testbots") .. "/activity.lua") end
local gf = io.open(wp .. "/kc/gametest", "r")
if gf then gf:close(); dofile(core.get_modpath("kc_testbots") .. "/gametest.lua") end

local cf = io.open(wp .. "/kc/cmdtest", "r")
if cf then cf:close(); dofile(core.get_modpath("kc_testbots") .. "/cmdtest.lua") end
