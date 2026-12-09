-- Test příkazové fronty a příkazů miniher (simuluje hostitele: zapisuje do cmd.queue, čte cmd_result.json).
-- Výsledek: <svět>/kc/cmdtest_result.json
local wp = core.get_worldpath()
local G = kc_games
local R = {results = {}, checks = {}, errors = {}}
local function log(m) core.log("action", "[cmdtest] " .. m) end
local function save() local f = io.open(wp .. "/kc/cmdtest_result.json", "w"); if f then f:write(core.write_json(R)); f:close() end end
local function check(name, cond, extra) R.checks[#R.checks + 1] = {name = name, ok = cond and true or false, info = extra}; if not cond then R.errors[#R.errors + 1] = name end; log((cond and "OK  " or "FAIL ") .. name .. " " .. tostring(extra or "")) end
local seq = 0
local function readres()
  local f = io.open(wp .. "/kc/cmd_result.json", "r"); if not f then return {} end
  local t = core.parse_json(f:read("*a")) or {}; f:close(); return t
end
-- odešle příkaz, počká na výsledek; cb(result)
local function send(cmd, cb)
  seq = seq + 1
  local id = "t" .. seq
  cmd.id = id
  local f = io.open(wp .. "/kc/cmd.queue", "a"); f:write(core.write_json(cmd) .. "\n"); f:close()
  local tries = 0
  local function poll()
    local r = readres()[id]
    if r then
      R.results[#R.results + 1] = {cmd = cmd.cmd, ok = r.ok, msg = r.msg}
      log(cmd.cmd .. " -> " .. tostring(r.ok) .. " " .. tostring(r.msg))
      save(); cb(r)
    elseif tries > 24 then
      R.results[#R.results + 1] = {cmd = cmd.cmd, timeout = true}; R.errors[#R.errors + 1] = "timeout " .. cmd.cmd; save(); cb({ok = false, msg = "timeout"})
    else tries = tries + 1; core.after(0.5, poll) end
  end
  core.after(0.5, poll)
end
local function bots() local t = {} for _, p in ipairs(core.get_connected_players()) do if p:get_player_name():find("^Bot") then t[#t + 1] = p:get_player_name() end end table.sort(t) return t end
local function count(inv, item) local c = 0 for _, st in ipairs(inv:get_list("main") or {}) do if st:get_name() == item then c = c + st:get_count() end end return c end
local function wait_for(cond, secs, cb) local t = 0; local function w() if cond() then cb(true) elseif t > secs then cb(false) else t = t + 1; core.after(1, w) end end w() end

local steps = {}
local function S(f) steps[#steps + 1] = f end
local B
S(function(n) B = bots(); check("boti online >= 4", #B >= 4, #B); n() end)
S(function(n)
  send({cmd = "give_item", names = {B[1], "NeniOnline"}, item = "mcl_core:diamond", count = 70}, function(r)
    check("give_item ok", r.ok, r.msg)
    check("give_item msg offline", r.msg and r.msg:find("offline"), r.msg)
    check("give_item 70 diamantů", count(core.get_player_by_name(B[1]):get_inventory(), "mcl_core:diamond") >= 70)
    n() end)
end)
S(function(n) send({cmd = "give_item", names = {B[1]}, item = "mcl_neexistuje:x"}, function(r) check("give_item neexistující -> ok=false", r.ok == false, r.msg); n() end) end)
S(function(n) send({cmd = "clear_inv", names = {B[1]}}, function(r) check("clear_inv", r.ok and count(core.get_player_by_name(B[1]):get_inventory(), "mcl_core:diamond") == 0, r.msg); n() end) end)
S(function(n) core.get_player_by_name(B[2]):set_hp(5); send({cmd = "heal", target = "all"}, function(r) check("heal all", r.ok and core.get_player_by_name(B[2]):get_hp() == 20, r.msg); n() end) end)
S(function(n) send({cmd = "tp_to", name = B[1], to = B[2]}, function(r) check("tp_to", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "bring", target = {names = {B[3]}}, to_name = B[2]}, function(r) check("bring", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "gamemode", names = {B[1]}, mode = "creative"}, function(r) check("gamemode creative", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "set_rule", key = "mobs", value = false}, function(r) check("set_rule mobs", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "set_rule", key = "mobs", value = true}, function(r) check("set_rule mobs zpět", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "set_rule", key = "pvp", value = true}, function(r) check("set_rule pvp", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "set_rule", key = "difficulty", value = 2}, function(r) check("set_rule difficulty", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "set_rule", key = "blbost", value = 1}, function(r) check("set_rule neznámé -> false", r.ok == false, r.msg); n() end) end)
S(function(n)
  local t0 = core.get_timeofday()
  send({cmd = "set_rule", key = "time_speed", value = 1000}, function(r)
    check("set_rule time_speed", r.ok, r.msg)
    core.after(4, function()
      local d = (core.get_timeofday() - t0) % 1
      R.tod_delta_4s_at_1000 = d
      check("time_speed živě (delta > 0.03)", d > 0.03, d)
      send({cmd = "set_rule", key = "time_speed", value = 72}, function() n() end)
    end)
  end)
end)
S(function(n) send({cmd = "weather", value = "rain"}, function(r) check("weather", r.ok, r.msg); send({cmd = "weather", value = "clear"}, function() n() end) end) end)
S(function(n) send({cmd = "neexistuje"}, function(r) check("neznámý příkaz -> false", r.ok == false, r.msg); n() end) end)
S(function(n) send({cmd = "say", text = "test"}, function(r) check("say", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "freeze", names = {B[2]}}, function(r) check("freeze", r.ok, r.msg); send({cmd = "unfreeze", names = {B[2]}}, function(r2) check("unfreeze", r2.ok, r2.msg); n() end) end) end)
S(function(n) send({cmd = "bring", names = {B[2]}}, function(r) check("bring bez cíle (spawn)", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "kit_save", kit = "tmpkit", name = "Tmp", items = {"mcl_core:apple 2"}}, function(r)
  send({cmd = "kit_delete", kit = "tmpkit"}, function(r2) check("kit_delete vlastní", r2.ok, r2.msg)
    send({cmd = "kit_delete", kit = "knight"}, function(r3) check("kit_delete vestavěná -> false", r3.ok == false, r3.msg); n() end) end) end) end)
-- hry
S(function(n) wait_for(function() return G.status().maps_built end, 240, function(ok) check("mapy postaveny", ok); n() end) end)
S(function(n) send({cmd = "game_cfg", mode = "ffa", arena = "arena", kit = "knight", rounds = 3, min_players = 2, countdown = 3, grace = 10, shrink = 20, round_time = 90, border = true}, function(r) check("game_cfg", r.ok, r.msg); n() end) end)
S(function(n)
  send({cmd = "game_start", everyone = true}, function(r)
    check("game_start ok", r.ok, r.msg)
    wait_for(function() return G.status().state == "running" end, 40, function(ok)
      check("hra běží", ok)
      local p = core.get_player_by_name(B[1])
      check("creative -> survival při startu", mcl_gamemode.get_gamemode(p) == "survival", mcl_gamemode.get_gamemode(p))
      n() end)
  end)
end)
S(function(n) send({cmd = "game_start"}, function(r) check("game_start za běhu -> false", r.ok == false, r.msg); n() end) end)
S(function(n) send({cmd = "game_cfg", rounds = 5}, function(r) check("game_cfg za běhu -> false", r.ok == false, r.msg); n() end) end)
S(function(n) send({cmd = "game_cfg_live", round_time = 120, friendly_fire = true}, function(r) check("game_cfg_live", r.ok, r.msg); n() end) end)
S(function(n)
  send({cmd = "game_pause"}, function(r)
    check("game_pause", r.ok, r.msg)
    local s1 = G.status()
    check("status.paused", s1.paused == true)
    core.after(4, function()
      local s2 = G.status()
      check("čas stojí při pauze", math.abs(s2.time_left - s1.time_left) <= 1, s1.time_left .. " vs " .. s2.time_left)
      send({cmd = "game_resume"}, function(r2) check("game_resume", r2.ok, r2.msg); n() end)
    end)
  end)
end)
S(function(n) send({cmd = "player_remove", name = B[4]}, function(r) check("player_remove", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "player_add", name = B[4]}, function(r) check("player_add", r.ok and G.is_ingame(B[4]), r.msg); n() end) end)
S(function(n) send({cmd = "player_revive", name = B[4]}, function(r) check("player_revive živého -> false", r.ok == false, r.msg); n() end) end)
S(function(n) send({cmd = "team_move", name = B[3], team = "red"}, function(r) check("team_move", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "kit_give", target = "ingame", kit = "tank", clear = true}, function(r) check("kit_give ingame", r.ok, r.msg); n() end) end)
S(function(n) send({cmd = "round_skip", winner = B[1]}, function(r) check("round_skip", r.ok, r.msg); n() end) end)
S(function(n) core.after(2, function() local s = G.status(); check("po skipu: roundend", s.state == "roundend" or s.state == "countdown", s.state); check("skóre vítěze", (s.scores[1] and s.scores[1].name == B[1]), core.write_json(s.scores)); n() end) end)
S(function(n) wait_for(function() return G.status().state == "running" and G.status().round == 2 end, 40, function(ok) check("kolo 2 běží", ok); n() end) end)
S(function(n) send({cmd = "round_restart"}, function(r) check("round_restart", r.ok, r.msg); n() end) end)
S(function(n) wait_for(function() return G.status().state == "running" end, 40, function(ok) check("po restartu běží", ok, G.status().round); n() end) end)
S(function(n) send({cmd = "game_stop"}, function(r)
  check("game_stop", r.ok, r.msg)
  core.after(1, function()
    check("stav idle", G.status().state == "idle", G.status().state)
    local p = core.get_player_by_name(B[1])
    check("creative obnoven po hře", mcl_gamemode.get_gamemode(p) == "creative", mcl_gamemode.get_gamemode(p))
    n()
  end) end) end)
S(function(n) send({cmd = "game_stop"}, function(r) check("game_stop bez hry -> false", r.ok == false, r.msg); n() end) end)
S(function(n)
  local f = io.open(wp .. "/kc/items.json", "r")
  local t = f and core.parse_json(f:read("*a")); if f then f:close() end
  local c, withicon, diamond = 0, 0, nil
  if t and t.items then for _, it in ipairs(t.items) do c = c + 1; if it.icon ~= "" then withicon = withicon + 1 end; if it.name == "mcl_core:diamond" then diamond = it end end end
  R.items = {count = c, with_icon = withicon, diamond = diamond}
  check("items.json má položky", c > 300, c)
  check("items.json ikony", withicon > c * 0.8, withicon .. "/" .. c)
  check("diamant: popis a ikona", diamond and diamond.desc ~= "" and diamond.icon ~= "" and not diamond.desc:find("\27"), diamond and (diamond.desc .. " " .. diamond.icon))
  n()
end)
S(function(n)
  local f = io.open(wp .. "/kc/players.json", "r"); local ok = f ~= nil; if f then f:close() end
  check("players.json existuje", ok)
  local f2 = io.open(wp .. "/kc/stats.json", "r"); local t = f2 and core.parse_json(f2:read("*a")); if f2 then f2:close() end
  check("stats.json zone + gm", t and t.zone and t.players[1] and t.players[1].gm ~= nil, t and t.players[1] and core.write_json(t.players[1]))
  n()
end)
local i = 0
local function run() i = i + 1; if steps[i] then local ok, e = pcall(steps[i], run); if not ok then R.errors[#R.errors + 1] = "step " .. i .. ": " .. tostring(e); log("CHYBA step " .. i .. " " .. tostring(e)); save(); run() end else R.finished = true; R.mem_kb = collectgarbage("count"); save(); log("HOTOVO chyb: " .. #R.errors) end end
core.after(12, function()
  local function chk() if #bots() >= 4 then core.after(5, run) else core.after(3, chk) end end
  chk()
end)
