-- KomenskyCraft: statistiky, živá mapa, spawn s truhlou, questy, příkazy z administrace, katalog itemů.
-- Zapisuje JSON do <svět>/kc/ ; hostitelská aplikace ho čte a zobrazuje.
-- Defenzivní kód: žádná chyba v callbacku nesmí shodit server ani zastavit hru žákům (vše přes pcall).
local S = core.get_mod_storage()
local wp = core.get_worldpath() .. "/kc"
core.mkdir(wp)
local started = os.time()

-- ---------------------------------------------------------------- ochrana před chybami
local err_t = {}
local function logerr(tag, e)
  local t = os.time()
  if (err_t[tag] or 0) + 5 > t then return end
  err_t[tag] = t
  core.log("error", "[kc_core] " .. tostring(tag) .. ": " .. tostring(e))
end
local function guard(tag, f)
  return function(...)
    local args, n = {...}, select("#", ...)
    local r1, r2
    local ok, e = xpcall(function() r1, r2 = f(unpack(args, 1, n)) end, function(m) return debug.traceback(tostring(m), 2) end)
    if not ok then logerr(tag, e); return nil end
    return r1, r2
  end
end
local function reg(name, f, ...)
  local g
  if name == "register_on_player_hpchange" then
    g = function(p, hc, reason)
      local ok, r = pcall(f, p, hc, reason)
      if ok and type(r) == "number" then return r end
      if not ok then logerr(name, r) end
      return hc
    end
  else
    g = guard(name, f)
  end
  return core[name](g, ...)
end
local function after(t, f, ...)
  local args, n = {...}, select("#", ...)
  return core.after(t, guard("after", function() return f(unpack(args, 1, n)) end))
end

local function load_json(key, default)
  local ok, v = pcall(function()
    local raw = S:get_string(key)
    if raw == "" then return default end
    return core.parse_json(raw) or default
  end)
  if ok and v ~= nil then return v end
  return default
end
local function save_json(key, v) S:set_string(key, core.write_json(v)) end
local function atomic_write(path, text)
  -- core.safe_file_write je atomické (tmp + rename) i na Windows
  return core.safe_file_write(path, text)
end

kc_core = {}

-- ---------------------------------------------------------------- statistiky
local pstats = load_json("pstats", {})
local function ps(name)
  local t = pstats[name]
  if not t then
    t = {playtime = 0, dug = 0, placed = 0, crafted = 0, deaths = 0, distance = 0, kills = 0, quests = {}, coins = 0}
    pstats[name] = t
  end
  t.quests = t.quests or {}
  for _, k in ipairs({"playtime", "dug", "placed", "crafted", "deaths", "distance", "kills", "coins"}) do t[k] = t[k] or 0 end
  return t
end

-- dlaždice mapy: označení "špinavé" po změně terénu
local dirty_tiles = {}   -- klíč -> ymid
local dirty_count = 0
local function mark_tile_dirty(pos)
  if not pos then return end
  if kc_games and kc_games.in_zone and kc_games.in_zone(pos) then return end
  local key = math.floor(pos.x / 16) .. "," .. math.floor(pos.z / 16)
  if not dirty_tiles[key] then
    if dirty_count >= 400 then return end -- omezení paměti
    dirty_count = dirty_count + 1
    dirty_tiles[key] = math.floor(pos.y)
  end
end

reg("register_on_dignode", function(pos, oldnode, digger)
  if digger and digger.is_player and digger:is_player() then
    local s = ps(digger:get_player_name()); s.dug = s.dug + 1
  end
  mark_tile_dirty(pos)
end)
reg("register_on_placenode", function(pos, node, placer)
  if placer and placer.is_player and placer:is_player() then
    local s = ps(placer:get_player_name()); s.placed = s.placed + 1
  end
  mark_tile_dirty(pos)
end)
reg("register_on_craft", function(itemstack, player)
  if player and player.is_player and player:is_player() then
    local n = ps(player:get_player_name()); n.crafted = n.crafted + itemstack:get_count()
  end
end)
reg("register_on_dieplayer", function(player)
  local n = ps(player:get_player_name()); n.deaths = n.deaths + 1
end)

-- ---------------------------------------------------------------- questy / příběh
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

local MAX_TILES = 3000 -- strop počtu dlaždic v paměti (~1 MB base64)
-- dlaždice se načítají ze souboru map.json (ne z mod storage), ts drží jen krátký seznam v paměti
local tiles, tile_ts, tile_count = {}, {}, 0
do
  local f = io.open(wp .. "/map.json", "r")
  local t
  if f then local raw = f:read("*a"); f:close(); t = core.parse_json(raw) end
  if type(t) ~= "table" then t = load_json("tiles", {}) end
  if type(t) == "table" then
    for k, v in pairs(t) do
      if type(v) == "string" and tile_count < MAX_TILES then tiles[k] = v; tile_ts[k] = 0; tile_count = tile_count + 1 end
    end
  end
  S:set_string("tiles", "") -- uvolní duplicitní kopii v mod storage
end
local tiles_dirty = false
local tiles_rev = tonumber(S:get_string("tiles_rev")) or 0
local solid_cache = {}
local function is_air_like(name)
  local v = solid_cache[name]
  if v == nil then
    local d = core.registered_nodes[name]
    v = (name == "air" or name == "ignore") or (d and (d.walkable == false) and not (d.liquidtype and d.liquidtype ~= "none")) or false
    solid_cache[name] = v
  end
  return v
end

-- vrací png (base64) a počet "ignore" sloupců; VoxelManip se uvolní hned
local function render_column_tile(bx, bz, ymid)
  local minp = {x = bx * 16, y = ymid - 40, z = bz * 16}
  local maxp = {x = bx * 16 + 15, y = ymid + 60, z = bz * 16 + 15}
  local vm = VoxelManip()
  local e1, e2 = vm:read_from_map(minp, maxp)
  local data = vm:get_data()
  local area = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
  local rows = {}
  local any, ign = false, 0
  for z = 15, 0, -1 do
    for x = 0, 15 do
      local wx, wz = bx * 16 + x, bz * 16 + z
      local col = {20, 20, 24}
      local hit_ignore = false
      for y = maxp.y, minp.y, -1 do
        local id = data[area:index(wx, y, wz)]
        local name = core.get_name_from_content_id(id)
        if name == "ignore" then hit_ignore = true end
        if not is_air_like(name) then
          col = node_color(name)
          local shade = 0.75 + math.min(0.35, math.max(0, (y - (ymid - 30)) / 200))
          col = {math.min(255, col[1] * shade), math.min(255, col[2] * shade), math.min(255, col[3] * shade)}
          any = true
          hit_ignore = false
          break
        end
      end
      if hit_ignore then ign = ign + 1 end
      rows[#rows + 1] = string.char(math.floor(col[1]), math.floor(col[2]), math.floor(col[3]), 255)
    end
  end
  data = nil; vm = nil
  if not any then return nil, ign end
  return core.encode_base64(core.encode_png(16, 16, table.concat(rows), 6)), ign
end

local retry_tiles = {}   -- klíč -> {t = čas dalšího pokusu, y = ymid}
local retry_count = 0
local function build_tile(key, bx, bz, ymid, budget_used)
  local png, ign = render_column_tile(bx, bz, ymid)
  if ign > 0 then
    -- neúplná data: nehlásit jako hotovou, zkusit znovu za 60 s
    if not retry_tiles[key] and retry_count < 200 then retry_count = retry_count + 1 end
    retry_tiles[key] = {t = os.time() + 60, y = ymid}
    return
  end
  if retry_tiles[key] then retry_tiles[key] = nil; retry_count = math.max(0, retry_count - 1) end
  if png then
    if tiles[key] ~= png then
      if not tiles[key] then
        if tile_count >= MAX_TILES then return end
        tile_count = tile_count + 1
      end
      tiles[key] = png; tile_ts[key] = os.time(); tiles_dirty = true
    end
  end
end

local function update_map()
  local budget = 6  -- nejvýše 6 dlaždic na průchod
  -- 1) změněné dlaždice (kopání/stavění)
  for key, y in pairs(dirty_tiles) do
    if budget <= 0 then break end
    dirty_tiles[key] = nil; dirty_count = math.max(0, dirty_count - 1)
    local bx, bz = key:match("^(-?%d+),(-?%d+)$")
    if bx then budget = budget - 1; build_tile(key, tonumber(bx), tonumber(bz), y) end
  end
  -- 2) opakování neúplných
  if budget > 0 then
    local now = os.time()
    for key, r in pairs(retry_tiles) do
      if budget <= 0 then break end
      if r.t <= now then
        local bx, bz = key:match("^(-?%d+),(-?%d+)$")
        r.t = now + 60
        if bx then budget = budget - 1; build_tile(key, tonumber(bx), tonumber(bz), r.y) end
      end
    end
  end
  -- 3) nové dlaždice kolem hráčů (max. 25 okolních na hráče, ale celkový rozpočet 6)
  if budget > 0 then
    for _, p in ipairs(core.get_connected_players()) do
      if budget <= 0 then break end
      local pos = p:get_pos()
      local skip = kc_games and kc_games.in_zone and kc_games.in_zone(pos)
      if not skip then
        local bx, bz = math.floor(pos.x / 16), math.floor(pos.z / 16)
        for dx = -2, 2 do for dz = -2, 2 do
          local key = (bx + dx) .. "," .. (bz + dz)
          if budget > 0 and (not tiles[key] or (dx == 0 and dz == 0 and math.random(8) == 1)) and not retry_tiles[key] then
            budget = budget - 1
            build_tile(key, bx + dx, bz + dz, math.floor(pos.y))
          end
        end end
      end
    end
  end
end

local function save_tiles()
  if not tiles_dirty then return end
  tiles_dirty = false
  tiles_rev = tiles_rev + 1
  local js = core.write_json(tiles)
  atomic_write(wp .. "/map.json", js)
  atomic_write(wp .. "/tiles.json", js)
  atomic_write(wp .. "/tiles_rev", tostring(tiles_rev))
  S:set_string("tiles_rev", tostring(tiles_rev))
  js = nil
end

-- ---------------------------------------------------------------- zápis pro hostitelskou aplikaci
kc_pregen_state = nil
local function gm_of(p)
  if mcl_gamemode and mcl_gamemode.get_gamemode then
    local ok, g = pcall(mcl_gamemode.get_gamemode, p)
    if ok and (g == "creative" or g == "survival") then return g end
  end
  return "survival"
end
local function pinfo(name)
  if kc_games and kc_games.player_info then
    local ok, i = pcall(kc_games.player_info, name)
    if ok and type(i) == "table" then return i end
  end
  return {}
end
local function zone_of(pos)
  return (kc_games and kc_games.in_zone and kc_games.in_zone(pos)) and true or false
end
local function count_keys(t) local c = 0 for _ in pairs(t) do c = c + 1 end return c end

local function write_stats()
  local players, now = {}, os.time()
  for _, p in ipairs(core.get_connected_players()) do
    local name = p:get_player_name()
    local pos = p:get_pos()
    local info = core.get_player_information(name) or {}
    local s = ps(name)
    local gi = pinfo(name)
    players[#players + 1] = {
      name = name, x = math.floor(pos.x), y = math.floor(pos.y), z = math.floor(pos.z),
      hp = p:get_hp(), rtt_ms = math.floor((info.avg_rtt or 0) * 1000), playtime = math.floor(s.playtime),
      dug = s.dug, placed = s.placed, crafted = s.crafted, deaths = s.deaths, coins = s.coins,
      quests = count_keys(s.quests),
      zone = zone_of(pos), gm = gm_of(p), team = gi.team, ingame = gi.ingame and true or false, alive = gi.alive and true or false,
    }
  end
  local board = {}
  for name in pairs(pstats) do
    local s = ps(name)
    board[#board + 1] = {name = name, dug = s.dug, placed = s.placed, crafted = s.crafted, deaths = s.deaths,
      distance = math.floor(s.distance), playtime = math.floor(s.playtime), coins = s.coins, quests = count_keys(s.quests)}
  end
  local spawn = {x = 0, y = 0, z = 0}
  if mcl_spawn and mcl_spawn.get_world_spawn_pos then spawn = mcl_spawn.get_world_spawn_pos() end
  if kc_survival_spawn then spawn = kc_survival_spawn() or spawn end
  local zr = kc_games and kc_games.zone_rect and kc_games.zone_rect() or nil
  local qlist = {}
  for _, q in ipairs(QUESTS) do qlist[#qlist + 1] = {id = q.id, title = q.title, text = q.text} end
  local doc = {
    time = now, uptime = now - started, tod = math.floor(core.get_timeofday() * 24000),
    max_lag = math.max(0, (core.get_server_max_lag and core.get_server_max_lag() or 0) - (tonumber(core.settings:get('dedicated_server_step')) or 0.09)),
    online = #players, players = players, board = board,
    pregen = (kc_pregen_state and (function() local g = kc_pregen_state(); return {running = g.running, done = g.done, total = g.total} end)()) or nil,
    spawn = {x = math.floor(spawn.x), y = math.floor(spawn.y), z = math.floor(spawn.z)},
    quests = qlist, zone = zr,
    rules = (function()
      local ok, t = pcall(function() local f = io.open(wp .. "/config.json", "r"); if not f then return {} end local raw = f:read("*a"); f:close(); return core.parse_json(raw) or {} end)
      t = (ok and type(t) == "table") and t or {}
      return {pvp = t.pvp, mobs = t.mobs, difficulty = t.difficulty, time_speed = t.time_speed}
    end)(),
  }
  atomic_write(wp .. "/stats.json", core.write_json(doc))
end

-- pozice hráčů pro živou mapu: jen name,x,y,z,team,zone; zapisuje se pouze při změně
local last_players_json = ""
local function write_players()
  local list = {}
  for _, p in ipairs(core.get_connected_players()) do
    local name = p:get_player_name()
    local pos = p:get_pos()
    local gi = pinfo(name)
    list[#list + 1] = {name = name, x = math.floor(pos.x), y = math.floor(pos.y), z = math.floor(pos.z), team = gi.team, zone = zone_of(pos)}
  end
  local js = core.write_json(list)
  if js ~= last_players_json then
    last_players_json = js
    atomic_write(wp .. "/players.json", js)
  end
end

-- ---------------------------------------------------------------- jediný sdílený globalstep s intervaly
local last_pos = {}
local T = {s1 = 0, s5 = 0, map = 0, save = 0, cmd = 0, rules = 0}
local cmd_tick, rules_tick -- definováno níže
reg("register_globalstep", function(dt)
  for k in pairs(T) do T[k] = T[k] + dt end
  if T.s1 >= 1 then
    local el = T.s1; T.s1 = 0
    -- statistiky počítáme po sekundách (O(n), žádné vnořené smyčky)
    for _, p in ipairs(core.get_connected_players()) do
      local n = p:get_player_name()
      local s = ps(n); s.playtime = s.playtime + el
      local pos = p:get_pos()
      local lp = last_pos[n]
      if lp then
        local dx, dy, dz = pos.x - lp.x, pos.y - lp.y, pos.z - lp.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        if d < 60 then s.distance = s.distance + d end
      end
      last_pos[n] = pos
    end
    local ok, err = pcall(write_players)
    if not ok then logerr("write_players", err) end
  end
  if T.cmd >= 1 then T.cmd = 0; cmd_tick() end
  if T.s5 >= 5 then
    T.s5 = 0
    for _, p in ipairs(core.get_connected_players()) do check_quests(p) end
    local ok, err = pcall(write_stats)
    if not ok then logerr("write_stats", err) end
  end
  if T.rules >= 3 then T.rules = 0; rules_tick() end
  if T.map >= 8 then T.map = 0; local ok, err = pcall(update_map); if not ok then logerr("update_map", err) end end
  if T.save >= 30 then
    T.save = 0
    save_json("pstats", pstats)
    local ok, err = pcall(save_tiles)
    if not ok then logerr("save_tiles", err) end
  end
end)
reg("register_on_leaveplayer", function(p) last_pos[p:get_player_name()] = nil end)

reg("register_on_shutdown", function()
  save_json("pstats", pstats)
  tiles_dirty = true
  save_tiles()
end)

-- ---------------------------------------------------------------- bezpečný spawn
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
local function find_safe_spawn(cb, maxr)
  maxr = maxr or 60
  local function search()
    local best
    for r = 0, maxr, (maxr > 60 and 6 or 4) do
      for a = 0, 11 do
        local x, z = math.floor(math.cos(a * math.pi / 6) * r), math.floor(math.sin(a * math.pi / 6) * r)
        local y = surface_at(x, z)
        if y then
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
  end
  if maxr > 60 then search(); return end
  core.emerge_area({x = -64, y = -10, z = -64}, {x = 64, y = 100, z = 64}, function(_, _, remaining)
    if remaining > 0 then return end
    search()
  end)
end
-- Bezpečný cíl i bez uloženého spawnu: povrch pod pozicí spawnu světa (nikdy ne uvnitř skály).
function kc_spawn_or_safe()
  local sp = core.string_to_pos(S:get_string("kc_spawn"))
  if sp then return sp end
  local p = {x = 0, y = 0, z = 0}
  if mcl_spawn and mcl_spawn.get_world_spawn_pos then local w = mcl_spawn.get_world_spawn_pos(); if w then p = vector.round(w) end end
  pcall(core.load_area, {x = p.x - 1, y = -10, z = p.z - 1}, {x = p.x + 1, y = 150, z = p.z + 1})
  for y = 150, -10, -1 do
    local n = core.get_node_or_nil({x = p.x, y = y, z = p.z})
    if n and n.name ~= "air" and n.name ~= "ignore" then return {x = p.x + 0.5, y = y + 1, z = p.z + 0.5} end
  end
  return {x = p.x + 0.5, y = 30, z = p.z + 0.5}
end
local function ensure_spawn(cb)
  local saved = core.string_to_pos(S:get_string("kc_spawn"))
  if saved then if cb then cb(saved) end return end
  find_safe_spawn(function(pos)
    if not pos then
      core.log("warning", "[kc_core] bezpečný spawn nenalezen, zkusím znovu později")
      after(90, function() find_safe_spawn(function(p2)
        if not p2 or S:get_string("kc_spawn") ~= "" then return end
        S:set_string("kc_spawn", core.pos_to_string(p2))
        if mcl_spawn and mcl_spawn.set_world_spawn_pos then mcl_spawn.set_world_spawn_pos(p2, false) end
        core.log("action", "[kc_core] spawn světa (pozdě): " .. core.pos_to_string(p2))
      end, 240) end)
      if cb then cb(nil) end return
    end
    S:set_string("kc_spawn", core.pos_to_string(pos))
    S:set_string("spawn_chest", "")
    if mcl_spawn and mcl_spawn.set_world_spawn_pos then mcl_spawn.set_world_spawn_pos(pos, false) end
    core.log("action", "[kc_core] spawn světa: " .. core.pos_to_string(pos))
    if cb then cb(pos) end
  end)
end
after(3, function() ensure_spawn() end)
function kc_survival_spawn() return core.string_to_pos(S:get_string("kc_spawn")) end
reg("register_on_newplayer", function(player)
  after(0.5, function()
    local sp = core.string_to_pos(S:get_string("kc_spawn"))
    if sp and player:is_player() then player:set_pos({x = sp.x + math.random(-2, 2), y = sp.y, z = sp.z + math.random(-2, 2)}) end
  end)
end)
reg("register_on_joinplayer", function(player)
  after(1.5, function()
    if not player:is_player() then return end
    local sp = core.string_to_pos(S:get_string("kc_spawn"))
    local p = player:get_pos()
    local n = core.get_node_or_nil({x = p.x, y = p.y + 0.5, z = p.z})
    if sp and n and solid_land(n) then player:set_pos(sp) end
  end)
end)

-- ---------------------------------------------------------------- uvítání + spawn s truhlou
reg("register_on_joinplayer", function(player)
  local name = player:get_player_name()
  ps(name)
  after(2, function()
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
after(8, function() ensure_spawn(function() place_spawn_chest() end) end)
core.log("action", "[kc_core] načteno")

after(1, function()
  local missing = {}
  local function chk(n) local st = ItemStack(n); if not core.registered_items[st:get_name()] then missing[#missing + 1] = st:get_name() end end
  for _, i in ipairs(STARTER) do chk(i) end
  for _, q in ipairs(QUESTS) do for _, r in ipairs(q.reward) do chk(r) end end
  core.log("action", "[kc_core] chybějící předměty: " .. table.concat(missing, ", "))
end)

-- ---------------------------------------------------------------- katalog itemů (items.json)
-- Sestaví se jednorázově, zapíše do souboru a hned se uvolní z paměti.
local function clean_desc(s)
  if type(s) ~= "string" then return "" end
  s = s:gsub("\27%(T@[^)]*%)", ""):gsub("\27[EFT]", ""):gsub("\27%(c@[^)]*%)", "")
  s = s:gsub("\27", "")
  s = core.strip_colors and core.strip_colors(s) or s
  s = s:match("^[^\n]*") or ""
  s = s:gsub("^%s+", ""):gsub("%s+$", "")
  return s
end
kc_core.clean_desc = clean_desc

local DANGER_PATTERNS = {"bedrock", "command_block", "barrier", "spawner", "structure_block", "structure_void", "end_portal", "nether_portal", ":void", "debug", "light_block"}
local function icon_of(def)
  local cands = {def.inventory_image, def.wield_image}
  local t1 = def.tiles and def.tiles[1]
  if type(t1) == "table" then t1 = t1.name or t1.image end
  cands[#cands + 1] = t1
  for _, c in ipairs(cands) do
    if type(c) == "string" and c ~= "" then
      local m = c:match("^[%(]*([%w_%-%.]+%.png)")
      if m then return m end
    end
  end
  return ""
end
local function category_of(name, def, kind)
  local g = def.groups or {}
  if g.sword or name:find("bow", 1, true) and name:find("^mcl_bows") or name:find("trident", 1, true) or name:find("crossbow", 1, true) then return "zbraně" end
  if g.armor or g.armor_head or g.armor_torso or g.armor_legs or g.armor_feet then return "brnění" end
  if kind == "tool" then return "nástroje" end
  if g.food and g.food ~= 0 or g.eatable and g.eatable ~= 0 or def._mcl_saturation then return "jídlo" end
  if name:find("redstone", 1, true) or name:find("mesecons", 1, true) or g.mesecon or g.mesecon_conductor_craftable then return "redstone" end
  if kind == "node" then return "bloky" end
  if kind == "craftitem" then
    if g.spawn_egg or name:find("spawn_egg", 1, true) or name:find("potion", 1, true) then return "ostatní" end
    return "suroviny"
  end
  return "ostatní"
end
local function write_items()
  local list = {}
  for name, def in pairs(core.registered_items) do
    local skip = (name == "air" or name == "ignore" or name == "unknown" or name:find("^__builtin") or name:find("_flowing$") or name:find("_active$"))
    local g = def.groups or {}
    if g.not_in_creative_inventory and g.not_in_creative_inventory ~= 0 then skip = true end
    local desc = clean_desc(def.description)
    if desc == "" then skip = true end
    if not skip then
      local kind = core.registered_nodes[name] and "node" or (core.registered_tools[name] and "tool" or "craftitem")
      local danger = false
      for _, pat in ipairs(DANGER_PATTERNS) do if name:find(pat, 1, true) then danger = true; break end end
      list[#list + 1] = {name = name, desc = desc, cat = category_of(name, def, kind), icon = icon_of(def),
        stack = def.stack_max or 99, kind = kind, danger = danger}
    end
  end
  table.sort(list, function(a, b)
    if a.cat ~= b.cat then return a.cat < b.cat end
    local x, y = a.desc:lower(), b.desc:lower()
    if x ~= y then return x < y end
    return a.name < b.name
  end)
  atomic_write(wp .. "/items.json", core.write_json({v = 1, items = list}))
  local n = #list
  list = nil
  collectgarbage()
  core.log("action", "[kc_core] items.json: " .. n .. " předmětů")
end
local item_desc_cache = {}
local function item_desc(name)
  local d = item_desc_cache[name]
  if d then return d end
  local def = core.registered_items[name]
  d = def and clean_desc(def.description) or ""
  if d == "" then d = name end
  item_desc_cache[name] = d
  return d
end

-- ---------------------------------------------------------------- cíle příkazů
local function cplural(n, a, b, c) -- 1 hráči / 2-4 hráčům / 5+ hráčům (dativ)
  if n == 1 then return a elseif n >= 2 and n <= 4 then return b else return c end
end
-- Vrací seznam online hráčů (objekty) + info {missing = {jména}, requested = N, label = text}
local function resolve_targets(a, default_all)
  a = a or {}
  local out, seen, missing = {}, {}, {}
  local requested = 0
  local label = ""
  local function add(p) local n = p:get_player_name(); if not seen[n] then seen[n] = true; out[#out + 1] = p end end
  local function by_spec(spec)
    if spec == "all" then
      label = "všichni"
      for _, p in ipairs(core.get_connected_players()) do add(p) end
    elseif spec == "ingame" or spec == "lobby" then
      label = spec == "ingame" and "účastníci hry" or "lobby"
      for _, p in ipairs(core.get_connected_players()) do
        local ing = kc_games and kc_games.is_ingame and kc_games.is_ingame(p:get_player_name()) and true or false
        if (spec == "ingame") == ing then add(p) end
      end
    elseif type(spec) == "string" and spec:sub(1, 5) == "team:" then
      local id = spec:sub(6)
      label = "tým " .. id
      for _, p in ipairs(core.get_connected_players()) do
        local t = kc_games and kc_games.get_team and kc_games.get_team(p:get_player_name())
        if t == id then add(p) end
      end
    else
      return false
    end
    return true
  end
  local function by_names(list)
    for _, n in ipairs(list) do
      n = tostring(n)
      requested = requested + 1
      local p = core.get_player_by_name(n)
      if p then add(p) else missing[#missing + 1] = n end
    end
  end
  local tg = a.target
  if type(tg) == "table" and type(tg.names) == "table" then by_names(tg.names)
  elseif type(tg) == "string" then
    if not by_spec(tg) then by_names({tg}) end
  elseif type(a.names) == "table" then by_names(a.names)
  elseif type(a.name) == "string" and a.name ~= "" then
    by_names({a.name})
  elseif default_all then
    by_spec("all")
  end
  if requested == 0 then requested = #out end
  return out, {missing = missing, requested = requested, label = label}
end
kc_core.resolve_targets = resolve_targets
local function miss_text(info)
  if info.missing and #info.missing > 0 then return " (offline: " .. table.concat(info.missing, ", ") .. ")" end
  return ""
end
kc_core.miss_text = miss_text

-- ---------------------------------------------------------------- pravidla za běhu (set_rule)
local cmdfile, stopfile, cfgfile = wp .. "/cmd.queue", wp .. "/stop.flag", wp .. "/config.json"
local function cfg()
  local ok, t = pcall(function()
    local f = io.open(cfgfile, "r"); if not f then return {} end
    local raw = f:read("*a"); f:close()
    return core.parse_json(raw) or {}
  end)
  if ok and type(t) == "table" then return t end
  return {}
end
local function cfg_set(k, v)
  local c = cfg()
  c[k] = v
  atomic_write(cfgfile, core.write_json(c))
end
local function tobool(v)
  return v == true or v == "true" or v == 1 or v == "1" or v == "on" or v == "ano"
end
local rules = {mobs = true, difficulty = 1}
local function purge_mobs(only_hostile)
  local n = 0
  for id, le in pairs(core.luaentities) do
    if le and le.is_mob and le.object and (not only_hostile or le.type == "monster") then
      local ok = pcall(function() le.object:remove() end)
      if ok then n = n + 1 end
    end
  end
  return n
end
local function apply_mobs(v)
  rules.mobs = v
  core.settings:set_bool("mobs_spawn", v)
  if vl_tuning and vl_tuning.registered_settings then
    local s = vl_tuning.registered_settings["gamerule:doMobSpawning"]
    if s and s.set then pcall(s.set, s, v) end
  end
end
rules_tick = function()
  if not rules.mobs then purge_mobs(false)
  elseif rules.difficulty == 0 then purge_mobs(true) end
end
reg("register_on_mods_loaded", function()
  local c = cfg()
  if c.mobs ~= nil then apply_mobs(tobool(c.mobs)) end
  if c.difficulty ~= nil then rules.difficulty = tonumber(c.difficulty) or 1 end
  if c.time_speed ~= nil and tonumber(c.time_speed) then core.settings:set("time_speed", tostring(tonumber(c.time_speed))) end
  write_items()
end)
after(2, function()
  local f = io.open(wp .. "/items.json", "r")
  if f then f:close() else write_items() end
end)

local DIFF = {peaceful = 0, mirny = 0, ["pokojná"] = 0, easy = 1, lehka = 1, normal = 2, normalni = 2, hard = 3, tezka = 3}

-- ---------------------------------------------------------------- příkazy z hostitelské aplikace
-- Hostitel zapisuje řádky JSON do kc/cmd.queue; mod je každou vteřinu zpracuje.
-- Každý handler vrací ok(bool), msg(česky). Výsledky: kc/cmd_result.json (max 50, atomicky).
local HANDLERS = {}
kc_core.HANDLERS = HANDLERS
local function need_player(name)
  local p = core.get_player_by_name(tostring(name or ""))
  if not p then return nil, "Hráč „" .. tostring(name) .. "“ není online." end
  return p
end
local function pos_from(a)
  local x, y, z = tonumber(a.x), tonumber(a.y), tonumber(a.z)
  if not (x and y and z) then return nil end
  local lim = 31000
  if math.abs(x) > lim or math.abs(y) > lim or math.abs(z) > lim then return nil end
  return {x = x, y = y, z = z}
end
local function is_ingame(n) return kc_games and kc_games.is_ingame and kc_games.is_ingame(n) end

HANDLERS.kick = function(a)
  local p, e = need_player(a.name); if not p then return false, e end
  core.kick_player(a.name, a.reason or "Vyhozen administrátorem")
  return true, "Hráč " .. a.name .. " vyhozen."
end
HANDLERS.ban = function(a)
  if not a.name or a.name == "" then return false, "Chybí jméno hráče." end
  core.ban_player(a.name); core.kick_player(a.name, "Zákaz od administrátora")
  return true, "Hráč " .. a.name .. " má zákaz."
end
HANDLERS.unban = function(a)
  if not a.name or a.name == "" then return false, "Chybí jméno." end
  core.unban_player_or_ip(a.name); return true, "Zákaz pro " .. a.name .. " zrušen."
end
HANDLERS.mute = function(a)
  if not core.player_exists(a.name or "") then return false, "Hráč neexistuje." end
  local p = core.get_player_privs(a.name); p.shout = nil; core.set_player_privs(a.name, p)
  return true, a.name .. " ztlumen."
end
HANDLERS.unmute = function(a)
  if not core.player_exists(a.name or "") then return false, "Hráč neexistuje." end
  local p = core.get_player_privs(a.name); p.shout = true; core.set_player_privs(a.name, p)
  return true, a.name .. " může zase psát."
end
HANDLERS.say = function(a)
  local t = tostring(a.text or "")
  if t == "" then return false, "Prázdná zpráva." end
  core.chat_send_all(core.colorize("#ffd23f", "[Učitel] " .. t)); return true, "Zpráva odeslána."
end
HANDLERS.tp = function(a)
  local pos = pos_from(a)
  if not pos then return false, "Neplatné souřadnice." end
  local list, info = resolve_targets(a)
  if #list == 0 then return false, "Hráč nenalezen" .. miss_text(info) end
  for _, p in ipairs(list) do p:set_pos(pos) end
  return true, "Přesunuto: " .. #list .. " " .. cplural(#list, "hráč", "hráči", "hráčů") .. miss_text(info)
end
HANDLERS.tp_spawn = function(a)
  local list, info = resolve_targets(a)
  if #list == 0 then return false, "Hráč nenalezen" .. miss_text(info) end
  local sp = kc_spawn_or_safe()
  if not sp then return false, "Spawn zatím není určen." end
  for _, p in ipairs(list) do p:set_pos(sp) end
  return true, "Na spawn přesunuto: " .. #list .. miss_text(info)
end
HANDLERS.tp_to = function(a)
  local p, e = need_player(a.name); if not p then return false, e end
  local to, e2 = need_player(a.to); if not to then return false, e2 end
  if p:get_player_name() == to:get_player_name() then return false, "Hráč už tam je." end
  p:set_pos(to:get_pos())
  return true, a.name .. " přesunut k hráči " .. a.to .. "."
end
HANDLERS.bring = function(a)
  local dest
  if a.to_name and a.to_name ~= "" then
    local t, e = need_player(a.to_name); if not t then return false, e end
    dest = t:get_pos()
  else
    dest = pos_from(a)
  end
  if not dest then
    -- bez cíle: na spawn světa
    dest = kc_spawn_or_safe()
  end
  if not dest then return false, "Chybí cíl (to_name nebo x,y,z) a spawn není určen." end
  local list, info = resolve_targets(a)
  if #list == 0 then return false, "Nikdo k přivolání" .. miss_text(info) end
  local c = 0
  for _, p in ipairs(list) do
    if not (a.to_name and p:get_player_name() == a.to_name) then
      p:set_pos({x = dest.x + math.random(-2, 2) * 0.5, y = dest.y, z = dest.z + math.random(-2, 2) * 0.5}); c = c + 1
    end
  end
  return true, "Přivoláno: " .. c .. " " .. cplural(c, "hráč", "hráči", "hráčů") .. miss_text(info)
end
HANDLERS.time = function(a)
  local v = tonumber(a.value)
  if not v then return false, "Neplatný čas." end
  core.set_timeofday((v % 24000) / 24000)
  return true, "Čas nastaven na " .. math.floor(v % 24000) .. "."
end
HANDLERS.give_item = function(a)
  local st0 = ItemStack(tostring(a.item or ""))
  local iname = st0:get_name()
  if iname == "" or not core.registered_items[iname] then return false, "Předmět „" .. tostring(a.item) .. "“ neexistuje." end
  local count = tonumber(a.count)
  if not count and st0:get_count() > 1 then count = st0:get_count() end
  count = math.floor(math.max(1, math.min(9999, count or 1)))
  local smax = st0:get_stack_max(); if not smax or smax < 1 then smax = 1 end
  local on_full = a.on_full == "skip" and "skip" or "drop"
  local list, info = resolve_targets(a)
  if #list == 0 then return false, "Žádný hráč nenalezen" .. miss_text(info) end
  local given, full, drops = 0, 0, 0
  local desc = item_desc(iname)
  for _, p in ipairs(list) do
    local inv = p:get_inventory()
    local remaining, was_full = count, false
    while remaining > 0 do
      local n = math.min(remaining, smax)
      local st = ItemStack({name = iname, count = n})
      local left = inv:add_item("main", st)
      if not left:is_empty() then
        was_full = true
        if on_full == "drop" and drops < 200 then
          drops = drops + 1
          core.add_item(p:get_pos(), left)
          remaining = remaining - n
        else
          break
        end
      else
        remaining = remaining - n
      end
    end
    if was_full then full = full + 1 end
    if remaining < count or on_full == "drop" then
      given = given + 1
      core.chat_send_player(p:get_player_name(), core.colorize("#7ec8ff", "Učitel ti dal " .. count .. "× " .. desc))
    end
  end
  local extra = {}
  if full > 0 then extra[#extra + 1] = full .. " mělo plný inventář" .. (on_full == "drop" and " (předmět upuštěn)" or " (přeskočeno)") end
  if #info.missing > 0 then extra[#extra + 1] = #info.missing .. " offline" end
  local msg = "Dáno " .. given .. " " .. cplural(given, "hráči", "hráčům", "hráčům") .. " (" .. count .. "× " .. desc .. ")"
  if #extra > 0 then msg = msg .. " – " .. table.concat(extra, ", ") end
  return given > 0, given > 0 and msg or ("Nikomu se nepodařilo dát předmět" .. (full > 0 and " (plné inventáře)" or ""))
end
HANDLERS.give = function(a) return HANDLERS.give_item(a) end
HANDLERS.clear_inv = function(a)
  local list, info = resolve_targets(a)
  if #list == 0 then return false, "Žádný hráč nenalezen" .. miss_text(info) end
  for _, p in ipairs(list) do
    local inv = p:get_inventory()
    for lname, l in pairs(inv:get_lists()) do
      if lname == "main" or lname == "craft" or lname == "armor" or lname == "offhand" then
        for i = 1, #l do inv:set_stack(lname, i, ItemStack("")) end
      end
    end
    if mcl_armor and mcl_armor.update then pcall(mcl_armor.update, p) end
  end
  return true, "Inventář vymazán: " .. #list .. " " .. cplural(#list, "hráč", "hráči", "hráčů") .. miss_text(info)
end
HANDLERS.heal = function(a)
  local list, info = resolve_targets(a)
  if #list == 0 then return false, "Žádný hráč nenalezen" .. miss_text(info) end
  for _, p in ipairs(list) do
    local mx = (p:get_properties() or {}).hp_max or 20
    p:set_hp(mx)
    if mcl_hunger and mcl_hunger.set_hunger then pcall(mcl_hunger.set_hunger, p, 20) end
    if mcl_hunger and mcl_hunger.set_saturation then pcall(mcl_hunger.set_saturation, p, 20) end
  end
  return true, "Vyléčeno: " .. #list .. " " .. cplural(#list, "hráč", "hráči", "hráčů") .. miss_text(info)
end
HANDLERS.grant = function(a)
  if not core.player_exists(a.name or "") then return false, "Hráč neexistuje." end
  local p = core.get_player_privs(a.name); for _, k in ipairs(a.privs or {}) do p[k] = true end
  core.set_player_privs(a.name, p); return true, "Oprávnění přidána."
end
HANDLERS.revoke = function(a)
  if not core.player_exists(a.name or "") then return false, "Hráč neexistuje." end
  local p = core.get_player_privs(a.name); for _, k in ipairs(a.privs or {}) do p[k] = nil end
  core.set_player_privs(a.name, p); return true, "Oprávnění odebrána."
end
HANDLERS.coins = function(a)
  if not a.name or a.name == "" then return false, "Chybí jméno." end
  local s = ps(a.name); s.coins = (s.coins or 0) + (tonumber(a.value) or 0)
  return true, a.name .. " má " .. s.coins .. " mincí."
end
HANDLERS.gamemode = function(a)
  local mode = a.mode
  if mode ~= "creative" and mode ~= "survival" then return false, "Neznámý režim (creative nebo survival)." end
  if not (mcl_gamemode and mcl_gamemode.set_gamemode) then return false, "Herní režimy nejsou k dispozici." end
  local list, info = resolve_targets(a)
  if #list == 0 then return false, "Žádný hráč nenalezen" .. miss_text(info) end
  local ing = 0
  for _, p in ipairs(list) do
    if is_ingame(p:get_player_name()) then ing = ing + 1 end
    mcl_gamemode.set_gamemode(p, mode)
  end
  local msg = "Režim " .. (mode == "creative" and "tvořivý" or "přežití") .. ": " .. #list .. " " .. cplural(#list, "hráč", "hráči", "hráčů") .. miss_text(info)
  if ing > 0 then msg = msg .. ". Pozor: " .. ing .. " z nich je ve hře." end
  return true, msg
end
HANDLERS.set_rule = function(a)
  local key, v = tostring(a.key or ""), a.value
  if key == "pvp" then
    local b = tobool(v)
    core.settings:set_bool("enable_pvp", b)
    if kc_games and kc_games.set_survival_pvp then kc_games.set_survival_pvp(b) end
    cfg_set("pvp", b)
    return true, "PvP " .. (b and "zapnuto" or "vypnuto") .. " (platí ihned i po restartu)."
  elseif key == "mobs" then
    local b = tobool(v)
    apply_mobs(b)
    cfg_set("mobs", b)
    if not b then
      local n = purge_mobs(false)
      return true, "Moby vypnuty, odstraněno " .. n .. " existujících."
    end
    return true, "Moby zapnuty."
  elseif key == "difficulty" then
    local d = tonumber(v) or DIFF[tostring(v):lower()]
    if not d or d < 0 or d > 3 then return false, "Obtížnost: 0 (pokojná) až 3." end
    d = math.floor(d)
    rules.difficulty = d
    cfg_set("difficulty", d)
    if d == 0 then return true, "Pokojná obtížnost: nepřátelské moby se budou mazat." end
    return true, "Obtížnost " .. d .. " uložena (VoxeLibre rozlišuje za běhu jen pokojnou = 0)."
  elseif key == "time_speed" then
    local n = tonumber(v)
    if not n or n < 0 or n > 1000 then return false, "Rychlost času: číslo 0 až 1000 (výchozí 72)." end
    core.settings:set("time_speed", tostring(n))
    cfg_set("time_speed", n)
    return true, "Rychlost času " .. n .. " uložena."
  end
  return false, "Nepodporované pravidlo „" .. key .. "“ (pvp, mobs, difficulty, time_speed)."
end
HANDLERS.weather = function(a)
  local v = tostring(a.value or "")
  if v ~= "clear" and v ~= "rain" and v ~= "thunder" then return false, "Počasí: clear, rain nebo thunder." end
  if not (mcl_weather and mcl_weather.change_weather) then return false, "Počasí není na tomto serveru dostupné." end
  mcl_weather.change_weather(v == "clear" and "none" or v, nil, "kc_core")
  return true, "Počasí změněno: " .. ({clear = "jasno", rain = "déšť", thunder = "bouřka"})[v] .. "."
end
HANDLERS.save = function() save_json("pstats", pstats); tiles_dirty = true; save_tiles(); return true, "Uloženo." end
HANDLERS.regen_items = function() write_items(); return true, "Katalog předmětů obnoven." end

-- výsledky
local RESULT_PATH = wp .. "/cmd_result.json"
local results = {}
do
  local f = io.open(RESULT_PATH, "r")
  if f then
    local t = core.parse_json(f:read("*a")); f:close()
    if type(t) == "table" then results = t end
  end
end
local function write_results()
  local keys = {}
  for k, v in pairs(results) do keys[#keys + 1] = k end
  if #keys > 50 then
    table.sort(keys, function(x, y) return (results[x].t or 0) < (results[y].t or 0) end)
    for i = 1, #keys - 50 do results[keys[i]] = nil end
  end
  local tmp = RESULT_PATH .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return end
  f:write(core.write_json(results)); f:close()
  os.remove(RESULT_PATH)
  if not os.rename(tmp, RESULT_PATH) then atomic_write(RESULT_PATH, core.write_json(results)) end
end

local function run_command(a)
  local h = HANDLERS[a.cmd]
  local ok, r1, r2
  if h then
    ok, r1, r2 = pcall(h, a)
    if not ok then return false, "Chyba: " .. tostring(r1) end
    if r1 == nil then r1 = true end
    return r1 and true or false, r2 or (r1 and "Hotovo." or "Nepovedlo se.")
  end
  if kc_games and kc_games.command then
    local pok, handled, ok2, msg = pcall(kc_games.command, a)
    if not pok then return false, "Chyba: " .. tostring(handled) end
    if handled then return ok2 and true or false, msg or (ok2 and "Hotovo." or "Nepovedlo se.") end
  end
  return false, "Neznámý příkaz „" .. tostring(a.cmd) .. "“."
end

local function process_file(path)
  local f = io.open(path, "r")
  if not f then return end
  local lines = {}
  for l in f:lines() do if l:match("%S") then lines[#lines + 1] = l end end
  f:close()
  os.remove(path)
  local changed = false
  for _, l in ipairs(lines) do
    local a = core.parse_json(l)
    if type(a) == "table" and a.cmd then
      local ok, msg = run_command(a)
      core.log("action", "[kc_core] příkaz " .. tostring(a.cmd) .. (ok and " OK" or (" CHYBA " .. tostring(msg))))
      if a.id ~= nil and tostring(a.id) ~= "" then
        results[tostring(a.id)] = {ok = ok, msg = tostring(msg), t = os.time()}
        changed = true
      end
    elseif a == nil then
      core.log("warning", "[kc_core] nečitelný řádek příkazu")
    end
  end
  if changed then write_results() end
end

cmd_tick = function()
  local f = io.open(stopfile, "r")
  if f then f:close(); os.remove(stopfile); core.request_shutdown("Server se vypíná, svět je uložen.", false, 0); return end
  local procfile = cmdfile .. ".proc"
  if not os.rename(cmdfile, procfile) then return end
  process_file(procfile)
end
-- zapadlý cmd.queue.proc po pádu: zpracovat a smazat
after(2, function()
  local procfile = cmdfile .. ".proc"
  local f = io.open(procfile, "r")
  if f then f:close(); core.log("action", "[kc_core] zpracovávám zapadlý cmd.queue.proc"); process_file(procfile) end
end)

-- Registrační kód: nový hráč bez oprávnění interact musí zadat /kod <kód> (nastavuje učitel).
reg("register_on_joinplayer", function(player)
  local c = cfg()
  local name = player:get_player_name()
  if c.registration_code and c.registration_code ~= "" and not ps(name).registered then
    local p = core.get_player_privs(name)
    if not (p.server or p.privs) then
      p.interact = nil; p.shout = true; core.set_player_privs(name, p)
      after(3, function() core.chat_send_player(name, core.colorize("#ff8a65", "Pro hraní zadej kód od učitele: /kod <kód>")) end)
    end
  elseif c.registration_open == false and not ps(name).registered then
    after(1, function() core.kick_player(name, "Registrace nových hráčů je pozastavena.") end)
  end
  if not c.registration_code or c.registration_code == "" then ps(name).registered = true end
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

-- ---------------------------------------------------------------- ochrana před chybami třetích stran
reg("register_on_mods_loaded", function()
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
local pregen = {queue = {}, total = 0, done = 0, running = false}
local pregen_marker = wp .. "/pregen.done"
local function pregen_next()
  if #core.get_connected_players() > 4 then after(10, pregen_next); return end
  local job = table.remove(pregen.queue, 1)
  if not job then
    pregen.running = false
    local f = io.open(pregen_marker, "w"); if f then f:write("ok"); f:close() end
    core.log("action", "[kc_core] předgenerování dokončeno"); return
  end
  core.emerge_area(job[1], job[2], function(_, _, remaining)
    if remaining > 0 then return end
    pregen.done = pregen.done + 1
    after(0.3, pregen_next)
  end)
end
HANDLERS.pregen = function(a)
  if pregen.running then return false, "Předgenerování už běží." end
  local r = math.max(80, math.min(tonumber(a.radius) or 400, 3000))
  local sp = {x = 0, z = 0}
  if mcl_spawn and mcl_spawn.get_world_spawn_pos then local p = mcl_spawn.get_world_spawn_pos(); sp = {x = p.x, z = p.z} end
  local step = 64
  pregen.queue = {}
  for x = -r, r, step do for z = -r, r, step do
    pregen.queue[#pregen.queue + 1] = {{x = sp.x + x, y = -40, z = sp.z + z}, {x = sp.x + x + step - 1, y = 120, z = sp.z + z + step - 1}}
  end end
  table.sort(pregen.queue, function(p, q) return (p[1].x * p[1].x + p[1].z * p[1].z) < (q[1].x * q[1].x + q[1].z * q[1].z) end)
  pregen.total, pregen.done, pregen.running = #pregen.queue, 0, true
  core.log("action", "[kc_core] předgenerování: " .. pregen.total .. " bloků, poloměr " .. r)
  pregen_next()
  return true, "Předgenerování spuštěno (" .. pregen.total .. " bloků, poloměr " .. r .. ")."
end
after(20, function()
  local f = io.open(pregen_marker, "r")
  if f then f:close() return end
  if not pregen.running then HANDLERS.pregen({radius = 240}) end
end)
function kc_pregen_state() return pregen end
