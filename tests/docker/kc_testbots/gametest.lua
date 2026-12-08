-- Scénář testu miniher: 3 hry (FFA aréna, týmy pevnost, FFA ostrovy), simulované souboje, kontrola konce hry,
-- návratu inventáře, ducha a lobby. Výsledek: <svět>/kc/gametest_result.json
local wp = core.get_worldpath()
local G = kc_games
local R = {steps = {}, errors = {}, games = {}}
local function log(msg) R.steps[#R.steps + 1] = os.date("%H:%M:%S") .. " " .. msg; core.log("action", "[gametest] " .. msg) end
local function fail(msg) R.errors[#R.errors + 1] = msg; log("CHYBA " .. msg) end
local function save() local f = io.open(wp .. "/kc/gametest_result.json", "w"); if f then f:write(core.write_json(R)); f:close() end end
local function inv_sig(p)
  local inv = p:get_inventory(); local t = {}
  for _, l in ipairs({"main", "armor"}) do for _, st in ipairs(inv:get_list(l) or {}) do t[#t + 1] = st:to_string() end end
  return table.concat(t, "|")
end
local function bots() local t = {} for _, p in ipairs(core.get_connected_players()) do if p:get_player_name():find("^Bot") then t[#t + 1] = p:get_player_name() end end table.sort(t) return t end

local SCEN = {
  {mode = "ffa", arena = "arena", kit = "knight", rounds = 2},
  {mode = "teams", arena = "fort", kit = "archer", rounds = 2, teams = 2},
  {mode = "ffa", arena = "sky", kit = "diamond", rounds = 1},
}
if core.settings:get("kc_test_scen") == "load" then
  SCEN = {{mode = "ffa", arena = "arena", kit = "knight", rounds = 2, min_players = 2, grace = 15, shrink = 70, round_time = 150}}
end
local idx = 0
local before = {}

local function wait_bots(n, cb)
  local function chk() if #bots() >= n and G.status().maps_built then cb() else core.after(3, chk) end end
  chk()
end

local function run_game()
  idx = idx + 1
  local sc = SCEN[idx]
  if not sc then R.finished = true; log("HOTOVO"); save(); return end
  local names = bots()
  before = {}
  for _, n in ipairs(names) do
    local p = core.get_player_by_name(n)
    p:get_inventory():add_item("main", ItemStack("mcl_core:diamond " .. idx))
    before[n] = inv_sig(p)
  end
  for _, n in ipairs(names) do G.join(n) end
  core.after(2, function()
    local cfg = {min_players = 2, countdown = 4, grace = 12, shrink = 25, round_time = 80, border = true}
    for k, v in pairs(sc) do cfg[k] = v end
    local ok, err = G.start(cfg)
    log("start " .. sc.mode .. "/" .. sc.arena .. " -> " .. tostring(ok) .. " " .. tostring(err or ""))
    if not ok then fail("start selhal") return end
    local seen = {}
    local rounds_seen = {}
    local game_t0 = os.time()
    local function tick()
      local st = G.status()
      seen[st.state] = true
      rounds_seen[st.round] = true
      if st.state == "running" then
        local alive = st.alive
        for _ = 1, math.max(1, math.floor(#alive / 6)) do
         if #alive >= 2 then
          local a = alive[math.random(#alive)]
          local v = alive[math.random(#alive)]
          if a ~= v then
            local pa, pv = core.get_player_by_name(a), core.get_player_by_name(v)
            if pa and pv then pa:set_pos(vector.add(pv:get_pos(), {x = 1, y = 0, z = 0})) end
            G.test_hit(a, v, 7)
          end
         end
        end
        -- jeden hráč mimo hranici, aby se otestovalo poškození hranicí
        if st.border_r > 0 and st.border_r < st.border_r0 - 4 and #alive >= 3 and not seen.outside then
          local n = alive[#alive]; local p = core.get_player_by_name(n)
          if p then seen.outside = true; p:set_pos({x = st.center.x + st.border_r0 - 1, y = p:get_pos().y + 1, z = st.center.z}); log("hráč " .. n .. " přesunut za hranici") end
        end
        -- ghost: vypadlý hráč musí být v ghost režimu
        for _, n in ipairs(names) do
          local p = core.get_player_by_name(n)
          local alive_set = {} for _, x in ipairs(alive) do alive_set[x] = true end
          if p and not alive_set[n] and st.players then
            for _, pl in ipairs(st.players) do
              if pl.name == n and not pl.alive and not seen["ghost_" .. n] then
                local pr = core.get_player_privs(n)
                if p:get_hp() > 0 and pr.noclip then seen["ghost_" .. n] = true end
              end
            end
          end
        end
      end
      if st.state == "idle" and seen.running then
        -- konec hry: kontroly
        local c = 0 for k in pairs(seen) do if tostring(k):find("^ghost_") then c = c + 1 end end
        local info = {game = idx, cfg = sc, states = {}, rounds_played = 0, ghosts_seen = c, winner = st.winner, inv_ok = true, back_in_lobby = true, privs_ok = true, duration_s = os.time() - game_t0}
        for k in pairs(seen) do if type(k) == "string" and not k:find("^ghost_") and k ~= "outside" then info.states[#info.states + 1] = k end end
        for _ in pairs(rounds_seen) do info.rounds_played = info.rounds_played + 1 end
        table.sort(info.states)
        for _, n in ipairs(names) do
          local p = core.get_player_by_name(n)
          if p then
            local sig = inv_sig(p)
            if sig ~= before[n] then info.inv_ok = false; fail("inventář " .. n .. " se nevrátil") end
            if not G.in_zone(p:get_pos()) then info.back_in_lobby = false end
            local pr = core.get_player_privs(n)
            if pr.noclip then info.privs_ok = false end
          end
        end
        R.games[#R.games + 1] = info
        log("konec hry " .. idx .. " vítěz: " .. tostring(st.winner))
        save()
        core.after(8, run_game)
        return
      end
      if os.time() - game_t0 > 400 then fail("hra " .. idx .. " nedoběhla do 400 s (stav " .. st.state .. ")"); R.games[#R.games + 1] = {game = idx, timeout = true}; save(); G.stop("test"); core.after(8, run_game); return end
      core.after(2, tick)
    end
    tick()
  end)
end

core.after(10, function() wait_bots(math.max(2, tonumber(core.settings:get("kc_test_bots")) or 6), function() log("boti připraveni: " .. #bots()); core.after(5, run_game) end) end)
