-- KomenskyCraft: statistiky, živá mapa, spawn s truhlou, questy.
-- Zapisuje JSON do <svět>/kc/ ; hostitelská aplikace ho čte a zobrazuje.
local S = core.get_mod_storage()
local wp = core.get_worldpath() .. "/kc"
core.mkdir(wp)
local started = os.time()

local function load_json(key, default)
  local raw = S:get_string(key)
  if raw == "" then return default end
  return core.parse_json(raw) or default
end
local function save_json(key, v) S:set_string(key, core.write_json(v)) end

-- ---------------------------------------------------------------- statistiky
local pstats = load_json("pstats", {})
local function ps(name)
  local t = pstats[name]
  if not t then
    t = {playtime = 0, dug = 0, placed = 0, crafted = 0, deaths = 0, distance = 0, kills = 0, quests = {}, coins = 0}
    pstats[name] = t
  end
  -- prázdné tabulky se v JSON ukládají jako null; po načtení doplníme výchozí hodnoty
  t.quests = t.quests or {}
  for _, k in ipairs({"playtime", "dug", "placed", "crafted", "deaths", "distance", "kills", "coins"}) do t[k] = t[k] or 0 end
  return t
end

core.register_on_dignode(function(pos, oldnode, digger)
  if digger and digger:is_player() then ps(digger:get_player_name()).dug = ps(digger:get_player_name()).dug + 1 end
end)
core.register_on_placenode(function(pos, node, placer)
  if placer and placer:is_player() then ps(placer:get_player_name()).placed = ps(placer:get_player_name()).placed + 1 end
end)
core.register_on_craft(function(itemstack, player)
  if player and player:is_player() then
    local n = ps(player:get_player_name()); n.crafted = n.crafted + itemstack:get_count()
  end
end)
core.register_on_dieplayer(function(player)
  local n = ps(player:get_player_name()); n.deaths = n.deaths + 1
end)

-- ---------------------------------------------------------------- questy / příběh
-- Příběh: Komenského kraj ožívá. Každý úkol má podmínku na statistice a odměnu.
local QUESTS = {
  {id = "wood",    title = "Dřevorubec",       text = "Vytěž 10 bloků (např. dřevo ze stromu).", need = function(s) return s.dug >= 10 end, reward = {"mcl_tools:axe_wood"}},
  {id = "craft",   title = "Řemeslník",        text = "Vyrob 8 předmětů (stůl, nářadí, pochodně).", need = function(s) return s.crafted >= 8 end, reward = {"mcl_torches:torch 16"}},
  {id = "builder", title = "Stavitel",         text = "Postav 50 bloků: dům, který tě ochrání před nocí.", need = function(s) return s.placed >= 50 end, reward = {"mcl_core:apple 6"}},
  {id = "miner",   title = "Horník",           text = "Vytěž 150 bloků. Hledej uhlí a železo v jeskyních.", need = function(s) return s.dug >= 150 end, reward = {"mcl_tools:pick_iron"}},
  {id = "walker",  title = "Průzkumník",       text = "Ujdi 1000 bloků a najdi vesnici s vesničany.", need = function(s) return s.distance >= 1000 end, reward = {"mcl_core:emerald 3"}},
  {id = "survivor",title = "Přeživší",         text = "Hraj 20 minut. Hlídej si srdíčka i hlad.", need = function(s) return s.playtime >= 1200 end, reward = {"mcl_core:diamond 2"}},
  {id = "master",  title = "Mistr kraje",      text = "Vytěž 600 bloků a postav 300 bloků. Kraj se tvým dílem proslaví.", need = function(s) return s.dug >= 600 and s.placed >= 300 end, reward = {"mcl_core:diamond 5", "mcl_core:emerald 10"}},
}
local function give(player, items)
  local inv = player:get_inventory()
  for _, it in ipairs(items) do
    local stack = ItemStack(it)
    if core.registered_items[stack:get_name()] then
      local left = inv:add_item("main", stack)
      if not left:is_empty() then core.add_item(player:get_pos(), left) end
    end
  end
end
local function check_quests(player)
  local name = player:get_player_name()
  local s = ps(name)
  for _, q in ipairs(QUESTS) do
    if not s.quests[q.id] and q.need(s) then
      s.quests[q.id] = os.time()
      s.coins = s.coins + 10
      give(player, q.reward)
      core.chat_send_player(name, core.colorize("#ffd23f", "★ Úkol splněn: " .. q.title .. " (+10 mincí)"))
      core.chat_send_all(core.colorize("#9be05a", name .. " splnil úkol „" .. q.title .. "“."))
    end
  end
end

-- ---------------------------------------------------------------- mapa (prozkoumané oblasti)
local KEYS = {
  {"water", {50, 110, 220}}, {"lava", {240, 110, 30}}, {"snow", {245, 248, 252}}, {"ice", {170, 210, 245}},
  {"sand", {222, 205, 150}}, {"gravel", {140, 135, 130}}, {"grass", {95, 160, 60}}, {"dirt", {120, 85, 55}},
  {"podzol", {95, 70, 40}}, {"leaves", {50, 120, 40}}, {"log", {90, 65, 35}}, {"tree", {90, 65, 35}},
  {"stone", {125, 125, 128}}, {"deepslate", {70, 70, 76}}, {"netherrack", {110, 40, 40}}, {"planks", {160, 125, 70}},
  {"cobble", {110, 110, 112}}, {"brick", {150, 80, 60}}, {"terracotta", {170, 100, 70}}, {"mycelium", {110, 90, 110}},
}
local color_cache = {}
local function node_color(name)
  local c = color_cache[name]
  if c then return c end
  c = {128, 128, 128}
  for _, kv in ipairs(KEYS) do
    if name:find(kv[1], 1, true) then c = kv[2]; break end
  end
  color_cache[name] = c
  return c
end

local tiles, dirty = load_json("tiles", {}), false
local solid_cache = {}
local function is_air_like(name)
  local v = solid_cache[name]
  if v == nil then
    local d = core.registered_nodes[name]
    v = (name == "air" or name == "ignore") or (d and (d.walkable == false) and not (d.liquidtype and d.liquidtype ~= "none")) or false
    -- rostliny a vzduch při pohledu shora přeskočíme, vodu nikoli
    solid_cache[name] = v
  end
  return v
end

local function render_column_tile(bx, bz, ymid)
  local minp = {x = bx * 16, y = ymid - 40, z = bz * 16}
  local maxp = {x = bx * 16 + 15, y = ymid + 60, z = bz * 16 + 15}
  local vm = VoxelManip()
  local e1, e2 = vm:read_from_map(minp, maxp)
  local data = vm:get_data()
  local area = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
  local rows = {}
  local any = false
  for z = 15, 0, -1 do
    for x = 0, 15 do
      local wx, wz = bx * 16 + x, bz * 16 + z
      local col = {20, 20, 24}
      for y = maxp.y, minp.y, -1 do
        local id = data[area:index(wx, y, wz)]
        local name = core.get_name_from_content_id(id)
        if not is_air_like(name) then
          col = node_color(name)
          local shade = 0.75 + math.min(0.35, math.max(0, (y - (ymid - 30)) / 200))
          col = {math.min(255, col[1] * shade), math.min(255, col[2] * shade), math.min(255, col[3] * shade)}
          any = true
          break
        end
      end
      rows[#rows + 1] = string.char(math.floor(col[1]), math.floor(col[2]), math.floor(col[3]), 255)
    end
  end
  if not any then return nil end
  return core.encode_base64(core.encode_png(16, 16, table.concat(rows), 6))
end

local map_timer = 0
local function update_map()
  local budget = 6  -- nejvýše 6 dlaždic na průchod, aby při mnoha hráčích nevznikl lag
  for _, p in ipairs(core.get_connected_players()) do
    local pos = p:get_pos()
    local bx, bz = math.floor(pos.x / 16), math.floor(pos.z / 16)
    local skip = kc_games and kc_games.in_zone and kc_games.in_zone(pos)
    for dx = -2, 2 do for dz = -2, 2 do
     if not skip then
      local key = (bx + dx) .. "," .. (bz + dz)
      if budget > 0 and (not tiles[key] or (dx == 0 and dz == 0 and math.random(4) == 1)) then
        budget = budget - 1
        local png = render_column_tile(bx + dx, bz + dz, math.floor(pos.y))
        if png and tiles[key] ~= png then tiles[key] = png; dirty = true end
      end
     end
    end end
  end
end

-- ---------------------------------------------------------------- zápis pro hostitelskou aplikaci
kc_pregen_state = nil
local function write_stats()
  local players, now = {}, os.time()
  for _, p in ipairs(core.get_connected_players()) do
    local name = p:get_player_name()
    local pos = p:get_pos()
    local info = core.get_player_information(name) or {}
    local s = ps(name)
    players[#players + 1] = {
      name = name, x = math.floor(pos.x), y = math.floor(pos.y), z = math.floor(pos.z),
      hp = p:get_hp(), rtt_ms = math.floor((info.avg_rtt or 0) * 1000), playtime = math.floor(s.playtime),
      dug = s.dug, placed = s.placed, crafted = s.crafted, deaths = s.deaths, coins = s.coins,
      quests = (function() local c = 0 for _ in pairs(s.quests) do c = c + 1 end return c end)(),
    }
  end
  local board = {}
  for name in pairs(pstats) do
    local s = ps(name)
    local q = 0 for _ in pairs(s.quests) do q = q + 1 end
    board[#board + 1] = {name = name, dug = s.dug, placed = s.placed, crafted = s.crafted, deaths = s.deaths,
      distance = math.floor(s.distance), playtime = math.floor(s.playtime), coins = s.coins, quests = q}
  end
  local spawn = {x = 0, y = 0, z = 0}
  if mcl_spawn and mcl_spawn.get_world_spawn_pos then spawn = mcl_spawn.get_world_spawn_pos() end
  if kc_survival_spawn then spawn = kc_survival_spawn() or spawn end
  local doc = {
    time = now, uptime = now - started, tod = math.floor(core.get_timeofday() * 24000),
    max_lag = math.max(0, (core.get_server_max_lag and core.get_server_max_lag() or 0) - (tonumber(core.settings:get('dedicated_server_step')) or 0.09)),
    online = #players, players = players, board = board,
    pregen = (kc_pregen_state and (function() local g = kc_pregen_state(); return {running = g.running, done = g.done, total = g.total} end)()) or nil,
    spawn = {x = math.floor(spawn.x), y = math.floor(spawn.y), z = math.floor(spawn.z)},
    quests = (function() local l = {} for _, q in ipairs(QUESTS) do l[#l + 1] = {id = q.id, title = q.title, text = q.text} end return l end)(),
  }
  core.safe_file_write(wp .. "/stats.json", core.write_json(doc))
end

local last_pos, acc, save_acc = {}, 0, 0
core.register_globalstep(function(dt)
  acc = acc + dt; map_timer = map_timer + dt; save_acc = save_acc + dt
  for _, p in ipairs(core.get_connected_players()) do
    local n = p:get_player_name()
    local s = ps(n); s.playtime = s.playtime + dt
    local pos = p:get_pos()
    local lp = last_pos[n]
    if lp then
      local d = vector.distance(pos, lp)
      if d < 20 then s.distance = s.distance + d end
    end
    last_pos[n] = pos
  end
  if acc >= 5 then
    acc = 0
    for _, p in ipairs(core.get_connected_players()) do check_quests(p) end
    local ok, err = pcall(write_stats)
    if not ok then core.log("error", "[kc_core] write_stats: " .. tostring(err)) end
  end
  if map_timer >= 8 then map_timer = 0; update_map() end
  if save_acc >= 30 then
    save_acc = 0
    save_json("pstats", pstats)
    if dirty then
      dirty = false
      save_json("tiles", tiles)
      core.safe_file_write(wp .. "/map.json", core.write_json(tiles))
    end
  end
end)

core.register_on_shutdown(function()
  save_json("pstats", pstats); save_json("tiles", tiles)
  core.safe_file_write(wp .. "/map.json", core.write_json(tiles))
end)

-- ---------------------------------------------------------------- bezpečný spawn
-- VoxeLibre bez nastaveného spawnu staví hráče na (0,8,0), což bývá uvnitř terénu (udušení hned po vstupu).
-- Při startu proto najdeme suchou, volnou plochu poblíž středu a nastavíme ji jako spawn světa.
local function solid_land(n)
  if not n then return false end
  local d = core.registered_nodes[n.name]
  if not d then return false end
  return d.walkable and d.liquidtype == "none" and not (d.groups and (d.groups.leaves or d.groups.leafdecay or d.groups.ice))
end
local function surface_at(x, z)
  for y = 100, -10, -1 do
    local n = core.get_node_or_nil({x = x, y = y, z = z})
    if not n then return nil end
    if solid_land(n) then
      local a1, a2 = core.get_node_or_nil({x = x, y = y + 1, z = z}), core.get_node_or_nil({x = x, y = y + 2, z = z})
      if a1 and a2 and a1.name == "air" and a2.name == "air" then return y + 1 end
      return nil
    end
  end
end
local function find_safe_spawn(cb)
  local c = {x = 0, y = 20, z = 0}
  core.emerge_area({x = -64, y = -10, z = -64}, {x = 64, y = 100, z = 64}, function(_, _, remaining)
    if remaining > 0 then return end
    local best
    for r = 0, 60, 4 do
      for a = 0, 7 do
        local x, z = math.floor(math.cos(a * math.pi / 4) * r), math.floor(math.sin(a * math.pi / 4) * r)
        local y = surface_at(x, z)
        if y then
          -- okolí 3x3 musí být suché a rovné
          local ok = true
          for dx = -1, 1 do for dz = -1, 1 do
            local y2 = surface_at(x + dx, z + dz)
            if not y2 or math.abs(y2 - y) > 1 then ok = false end
          end end
          if ok then best = {x = x + 0.5, y = y, z = z + 0.5}; break end
        end
      end
      if best then break end
    end
    cb(best)
  end)
end
local function ensure_spawn(cb)
  local saved = core.string_to_pos(S:get_string("kc_spawn"))
  if saved then if cb then cb(saved) end return end
  find_safe_spawn(function(pos)
    if not pos then core.log("warning", "[kc_core] bezpečný spawn nenalezen"); if cb then cb(nil) end return end
    S:set_string("kc_spawn", core.pos_to_string(pos))
    S:set_string("spawn_chest", "")
    if mcl_spawn and mcl_spawn.set_world_spawn_pos then mcl_spawn.set_world_spawn_pos(pos, false) end
    core.log("action", "[kc_core] spawn světa: " .. core.pos_to_string(pos))
    if cb then cb(pos) end
  end)
end
core.after(3, function() ensure_spawn() end)
function kc_survival_spawn() return core.string_to_pos(S:get_string("kc_spawn")) end
-- nový hráč nebo hráč uvnitř bloku -> na spawn
core.register_on_newplayer(function(player)
  core.after(0.5, function()
    local sp = core.string_to_pos(S:get_string("kc_spawn"))
    if sp and player:is_player() then player:set_pos({x = sp.x + math.random(-2, 2), y = sp.y, z = sp.z + math.random(-2, 2)}) end
  end)
end)
core.register_on_joinplayer(function(player)
  core.after(1.5, function()
    if not player:is_player() then return end
    local sp = core.string_to_pos(S:get_string("kc_spawn"))
    local p = player:get_pos()
    local n = core.get_node_or_nil({x = p.x, y = p.y + 0.5, z = p.z})
    if sp and n and solid_land(n) then player:set_pos(sp) end
  end)
end)

-- ---------------------------------------------------------------- uvítání + spawn s truhlou
core.register_on_joinplayer(function(player)
  local name = player:get_player_name()
  ps(name)
  core.after(2, function()
    if core.get_player_by_name(name) then
      core.chat_send_player(name, core.colorize("#7ec8ff", "Vítej v Komenského kraji, " .. name .. "!"))
      core.chat_send_player(name, "Kraj se probouzí: najdi vesnici, postav domov a splň úkoly (/ukoly). Truhla na spawnu ti pomůže na startu.")
    end
  end)
end)

core.register_chatcommand("ukoly", {
  description = "Zobrazí úkoly a postup",
  func = function(name)
    local s = ps(name)
    local out = {"Úkoly KomenskyCraft:"}
    for _, q in ipairs(QUESTS) do
      out[#out + 1] = (s.quests[q.id] and "[x] " or "[ ] ") .. q.title .. " – " .. q.text
    end
    return true, table.concat(out, "\n")
  end,
})
core.register_chatcommand("staty", {
  description = "Tvoje statistiky",
  func = function(name)
    local s = ps(name)
    return true, string.format("Čas %d min | vytěženo %d | postaveno %d | vyrobeno %d | smrtí %d | ušel %d | mince %d",
      math.floor(s.playtime / 60), s.dug, s.placed, s.crafted, s.deaths, math.floor(s.distance), s.coins)
  end,
})

local STARTER = {
  "mcl_torches:torch 16", "mcl_tools:pick_wood", "mcl_tools:axe_wood", "mcl_tools:shovel_wood",
  "mcl_tools:sword_wood", "mcl_core:apple 4", "mcl_farming:bread 4", "mcl_core:sapling 3", "mcl_beds:bed_red_bottom",
  "mcl_books:book 1", "mcl_core:coal_lump 8", "mcl_core:iron_ingot 3",
}
local function place_spawn_chest()
  if S:get_string("spawn_chest") ~= "" then return end
  local sp = {x = 0, y = 0, z = 0}
  if mcl_spawn and mcl_spawn.get_world_spawn_pos then sp = vector.round(mcl_spawn.get_world_spawn_pos()) end
  core.emerge_area(vector.subtract(sp, 8), vector.add(sp, 8), function(_, _, remaining)
    if remaining > 0 then return end
    local pos
    for dy = 12, -12, -1 do
      local p = {x = sp.x + 2, y = sp.y + dy, z = sp.z + 1}
      local up = {x = p.x, y = p.y + 1, z = p.z}
      local n, n2 = core.get_node_or_nil(p), core.get_node_or_nil(up)
      if n and n2 and n2.name == "air" and not is_air_like(n.name) and not n.name:find("water") then pos = up; break end
    end
    if not pos or not core.registered_nodes["mcl_chests:chest_small"] then return end
    core.set_node(pos, {name = "mcl_chests:chest_small", param2 = 2})
    local inv = core.get_meta(pos):get_inventory()
    for _, it in ipairs(STARTER) do
      local st = ItemStack(it)
      if core.registered_items[st:get_name()] then inv:add_item("main", st) end
    end
    local meta = core.get_meta(pos); meta:set_string("infotext", "Startovní truhla KomenskyCraft")
    S:set_string("spawn_chest", core.pos_to_string(pos))
    core.log("action", "[kc_core] Startovní truhla na " .. core.pos_to_string(pos))
  end)
end
core.after(8, function() ensure_spawn(function() place_spawn_chest() end) end)
core.log("action", "[kc_core] načteno")

-- diagnostika názvů (jen do logu)
core.after(1, function()
  local missing = {}
  local function chk(n) local st = ItemStack(n); if not core.registered_items[st:get_name()] then missing[#missing + 1] = st:get_name() end end
  for _, i in ipairs(STARTER) do chk(i) end
  for _, q in ipairs(QUESTS) do for _, r in ipairs(q.reward) do chk(r) end end
  core.log("action", "[kc_core] chybějící předměty: " .. table.concat(missing, ", "))
  local ch = {}
  for n in pairs(core.registered_nodes) do if n:find("^mcl_chests:chest") then ch[#ch + 1] = n end end
  core.log("action", "[kc_core] truhly: " .. table.concat(ch, ", "))
end)

-- ---------------------------------------------------------------- příkazy z hostitelské aplikace
-- Hostitel zapisuje řádky JSON do kc/cmd.queue; mod je každou vteřinu zpracuje.
-- Soubor kc/stop.flag znamená: bezpečně vypni server (uloží svět).
local cmdfile, stopfile, cfgfile = wp .. "/cmd.queue", wp .. "/stop.flag", wp .. "/config.json"
local function cfg()
  local f = io.open(cfgfile, "r"); if not f then return {} end
  local t = core.parse_json(f:read("*a")) or {}; f:close(); return t
end
local HANDLERS = {
  kick = function(a) core.kick_player(a.name, a.reason or "Vyhozen administrátorem") end,
  ban = function(a) core.ban_player(a.name); core.kick_player(a.name, "Zákaz od administrátora") end,
  unban = function(a) core.unban_player_or_ip(a.name) end,
  mute = function(a) local p = core.get_player_privs(a.name); p.shout = nil; core.set_player_privs(a.name, p) end,
  unmute = function(a) local p = core.get_player_privs(a.name); p.shout = true; core.set_player_privs(a.name, p) end,
  say = function(a) core.chat_send_all(core.colorize("#ffd23f", "[Učitel] " .. tostring(a.text))) end,
  tp = function(a) local p = core.get_player_by_name(a.name); if p then p:set_pos({x = a.x, y = a.y, z = a.z}) end end,
  tp_spawn = function(a) local p = core.get_player_by_name(a.name); if p and mcl_spawn then p:set_pos(mcl_spawn.get_world_spawn_pos()) end end,
  time = function(a) core.set_timeofday((tonumber(a.value) or 6000) / 24000) end,
  give = function(a) local p = core.get_player_by_name(a.name); if p then give(p, {a.item}) end end,
  grant = function(a) local p = core.get_player_privs(a.name); for _, k in ipairs(a.privs or {}) do p[k] = true end core.set_player_privs(a.name, p) end,
  revoke = function(a) local p = core.get_player_privs(a.name); for _, k in ipairs(a.privs or {}) do p[k] = nil end core.set_player_privs(a.name, p) end,
  coins = function(a) ps(a.name).coins = (ps(a.name).coins or 0) + (tonumber(a.value) or 0) end,
  gamemode = function(a)
    local p = core.get_player_by_name(a.name or "")
    if p and mcl_gamemode and mcl_gamemode.set_gamemode and (a.mode == "creative" or a.mode == "survival") then mcl_gamemode.set_gamemode(p, a.mode) end
  end,
  save = function() save_json("pstats", pstats); save_json("tiles", tiles) end,
}
local cmd_acc = 0
core.register_globalstep(function(dt)
  cmd_acc = cmd_acc + dt
  if cmd_acc < 1 then return end
  cmd_acc = 0
  local f = io.open(stopfile, "r")
  if f then f:close(); os.remove(stopfile); core.request_shutdown("Server se vypíná, svět je uložen.", false, 0); return end
  local procfile = cmdfile .. ".proc"
  if not os.rename(cmdfile, procfile) then return end
  f = io.open(procfile, "r")
  if not f then return end
  local lines = {}
  for l in f:lines() do lines[#lines + 1] = l end
  f:close(); os.remove(procfile)
  for _, l in ipairs(lines) do
    local a = core.parse_json(l)
    if a and HANDLERS[a.cmd] then
      local ok, err = pcall(HANDLERS[a.cmd], a)
      core.log("action", "[kc_core] příkaz " .. a.cmd .. (ok and " OK" or (" CHYBA " .. tostring(err))))
    elseif a and a.cmd and kc_games and kc_games.command and kc_games.command(a) then
      core.log("action", "[kc_core] příkaz her " .. a.cmd)
    end
  end
end)

-- Registrační kód: nový hráč bez oprávnění interact musí zadat /kod <kód> (nastavuje učitel).
core.register_on_joinplayer(function(player)
  local c = cfg()
  local name = player:get_player_name()
  if c.registration_code and c.registration_code ~= "" and not ps(name).registered then
    local p = core.get_player_privs(name)
    if not (p.server or p.privs) then
      p.interact = nil; p.shout = true; core.set_player_privs(name, p)
      core.after(3, function() core.chat_send_player(name, core.colorize("#ff8a65", "Pro hraní zadej kód od učitele: /kod <kód>")) end)
    end
  elseif c.registration_open == false and not ps(name).registered then
    core.after(1, function() core.kick_player(name, "Registrace nových hráčů je pozastavena.") end)
  end
end)
core.register_chatcommand("kod", {
  params = "<kód>", description = "Zadej registrační kód od učitele",
  func = function(name, param)
    local c = cfg()
    if c.registration_code and param == c.registration_code then
      local p = core.get_player_privs(name); p.interact = true; p.shout = true; p.home = true; core.set_player_privs(name, p)
      ps(name).registered = true
      return true, "Kód přijat, můžeš hrát!"
    end
    return false, "Špatný kód."
  end,
})
core.register_on_joinplayer(function(player) -- hráči bez kódu, kteří již byli registrováni, jsou OK
  local c = cfg()
  if not c.registration_code or c.registration_code == "" then ps(player:get_player_name()).registered = true end
end)

-- ---------------------------------------------------------------- ochrana před chybami třetích stran
-- VoxeLibre: čarodějnice po zmizelém cíli volá get_entity_id(nil objekt) a shodí celý server.
core.register_on_mods_loaded(function()
  if mcl_util and mcl_util.get_entity_id then
    local orig = mcl_util.get_entity_id
    mcl_util.get_entity_id = function(entity)
      local ok, res = pcall(orig, entity)
      if ok then return res end
      core.log("warning", "[kc_core] get_entity_id selhalo (ošetřeno): " .. tostring(res))
      return nil
    end
  end
end)

-- ---------------------------------------------------------------- předgenerování okolí spawnu
-- Při hře 15+ hráčů je největší zátěž generování nových oblastí; předgenerování ji přesune před hodinu.
local pregen = {queue = {}, total = 0, done = 0, running = false}
local pregen_marker = core.get_worldpath() .. "/kc/pregen.done"
local function pregen_next()
  -- při větším počtu hráčů se pauzuje, aby generování nezpůsobovalo lag
  if #core.get_connected_players() > 4 then core.after(10, pregen_next); return end
  local job = table.remove(pregen.queue, 1)
  if not job then
    pregen.running = false
    local f = io.open(pregen_marker, "w"); if f then f:write("ok"); f:close() end
    core.log("action", "[kc_core] předgenerování dokončeno"); return
  end
  core.emerge_area(job[1], job[2], function(_, _, remaining)
    if remaining > 0 then return end
    pregen.done = pregen.done + 1
    core.after(0.3, pregen_next)
  end)
end
HANDLERS.pregen = function(a)
  if pregen.running then return end
  local r = math.max(80, math.min(tonumber(a.radius) or 400, 3000))
  local sp = {x = 0, z = 0}
  if mcl_spawn and mcl_spawn.get_world_spawn_pos then local p = mcl_spawn.get_world_spawn_pos(); sp = {x = p.x, z = p.z} end
  local step = 64
  pregen.queue = {}
  for x = -r, r, step do for z = -r, r, step do
    pregen.queue[#pregen.queue + 1] = {{x = sp.x + x, y = -40, z = sp.z + z}, {x = sp.x + x + step - 1, y = 120, z = sp.z + z + step - 1}}
  end end
  table.sort(pregen.queue, function(a, b) return (a[1].x * a[1].x + a[1].z * a[1].z) < (b[1].x * b[1].x + b[1].z * b[1].z) end)
  pregen.total, pregen.done, pregen.running = #pregen.queue, 0, true
  core.log("action", "[kc_core] předgenerování: " .. pregen.total .. " bloků, poloměr " .. r)
  pregen_next()
end
-- Automatické předgenerování při prvním startu nového světa (poloměr 240; větší lze spustit v administraci)
core.after(20, function()
  local f = io.open(pregen_marker, "r")
  if f then f:close() return end
  if not pregen.running then HANDLERS.pregen({radius = 240}) end
end)
-- průběh do stats.json
local _ws = write_stats
write_stats = function() _ws() end
core.register_globalstep(function() end)
function kc_pregen_state() return pregen end
