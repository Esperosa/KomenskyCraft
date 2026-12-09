-- KomenskyCraft: minihry (PvP aréna, nebeské ostrovy, pevnost týmů), týmy, výbavy, lobby, ghost/spectator, žebříček.
-- Ovládá se z administrace (příkazy přes kc_core) nebo chatem (/hry, /tym, /lobby, /spec).
local core = core
local wp = core.get_worldpath()
local S = core.get_mod_storage()
local G = {}
local CMD = {}
kc_games = G

-- ------------------------------------------------------------------ ochrana před chybami (nic nesmí shodit hru žákům)
local err_t = {}
local function logerr(tag, e)
  local t = os.time()
  if (err_t[tag] or 0) + 5 > t then return end
  err_t[tag] = t
  core.log("error", "[kc_games] " .. tostring(tag) .. ": " .. tostring(e))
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
local manual_frozen = {}
local function tobool(v) return v == true or v == "true" or v == 1 or v == "1" or v == "on" end

local function jread(path, default)
  local f = io.open(path, "r")
  if not f then return default end
  local t = core.parse_json(f:read("*a"))
  f:close()
  if t == nil then return default end
  return t
end
local function jwrite(path, t) core.safe_file_write(path, core.write_json(t)) end
local function node(...)
  for _, n in ipairs({...}) do if core.registered_nodes[n] then return n end end
  return "air"
end
local function say_all(msg) core.chat_send_all(msg) end
local function say(name, msg) core.chat_send_player(name, msg) end
local C_GAME = "#ffd23f"
local function gmsg(text) return core.colorize(C_GAME, "[Hra] ") .. text end

-- ------------------------------------------------------------------ nastavení
local DEFAULT_CFG = {
  mode = "ffa",        -- ffa (všichni proti všem) | teams
  arena = "arena",     -- arena | sky | fort
  kit = "knight",
  rounds = 3,
  teams = 2,
  min_players = 2,
  countdown = 10,
  border = true,
  grace = 45,          -- s do začátku zmenšování hranice
  shrink = 120,        -- s zmenšování
  round_time = 420,    -- s limit kola
  friendly_fire = false,
  auto = false,
  survival_pvp = false,
}
local cfg = {}
for k, v in pairs(DEFAULT_CFG) do cfg[k] = v end
do
  local saved = jread(wp .. "/kc/game_cfg.json", nil)
  if type(saved) == "table" then for k, v in pairs(saved) do if DEFAULT_CFG[k] ~= nil then cfg[k] = v end end end
  local base = jread(wp .. "/kc/config.json", {})
  if base.pvp ~= nil then cfg.survival_pvp = base.pvp and true or false end
end
local function save_cfg() jwrite(wp .. "/kc/game_cfg.json", cfg) end

-- ------------------------------------------------------------------ týmy
local TEAMS = {
  {id = "red", name = "Červený", color = "#ff5555", clay = "mcl_colorblocks:hardened_clay_red", wool = "mcl_wool:red"},
  {id = "blue", name = "Modrý", color = "#5599ff", clay = "mcl_colorblocks:hardened_clay_blue", wool = "mcl_wool:blue"},
  {id = "green", name = "Zelený", color = "#55dd55", clay = "mcl_colorblocks:hardened_clay_green", wool = "mcl_wool:green"},
  {id = "yellow", name = "Žlutý", color = "#ffdd33", clay = "mcl_colorblocks:hardened_clay_yellow", wool = "mcl_wool:yellow"},
}
local TEAM_BY_ID = {}
for _, t in ipairs(TEAMS) do TEAM_BY_ID[t.id] = t end
local team_of = {}      -- jméno -> id týmu (trvale, mimo hru i ve hře)
do
  local saved = jread(wp .. "/kc/teams.json", {})
  if type(saved) == "table" then for n, t in pairs(saved) do if TEAM_BY_ID[t] then team_of[n] = t end end end
end
local function save_teams() jwrite(wp .. "/kc/teams.json", team_of) end
local function apply_nametag(p)
  local n = p:get_player_name()
  local t = TEAM_BY_ID[team_of[n] or ""]
  p:set_nametag_attributes({text = n, color = {a = 255, r = 255, g = 255, b = 255}})
  if t then
    local c = core.colorspec_to_table(t.color)
    p:set_nametag_attributes({text = n, color = {a = 255, r = c.r, g = c.g, b = c.b}})
  end
end
function G.set_team(name, id)
  if id == "" or id == "none" then team_of[name] = nil elseif TEAM_BY_ID[id] then team_of[name] = id else return false end
  save_teams()
  local p = core.get_player_by_name(name)
  if p then apply_nametag(p) end
  return true
end

-- ------------------------------------------------------------------ výbavy
local DEFAULT_KITS = {
  knight = {name = "Rytíř", items = {"mcl_tools:sword_iron", "mcl_tools:axe_iron", "mcl_core:apple 6", "mcl_farming:bread 6", "mcl_core:cobble 32"},
    armor = {"mcl_armor:helmet_iron", "mcl_armor:chestplate_iron", "mcl_armor:leggings_iron", "mcl_armor:boots_iron"}},
  archer = {name = "Lukostřelec", items = {"mcl_bows:bow", "mcl_bows:arrow 48", "mcl_tools:sword_stone", "mcl_farming:bread 6", "mcl_core:cobble 32"},
    armor = {"mcl_armor:helmet_leather", "mcl_armor:chestplate_leather", "mcl_armor:leggings_leather", "mcl_armor:boots_leather"}},
  tank = {name = "Tank", items = {"mcl_tools:sword_stone", "mcl_core:apple 8", "mcl_farming:bread 8", "mcl_core:cobble 48"},
    armor = {"mcl_armor:helmet_iron", "mcl_armor:chestplate_diamond", "mcl_armor:leggings_iron", "mcl_armor:boots_diamond"}},
  builder = {name = "Stavitel", items = {"mcl_tools:sword_iron", "mcl_tools:pick_iron", "mcl_core:cobble 128", "mcl_core:wood 64", "mcl_farming:bread 6"},
    armor = {"mcl_armor:chestplate_iron"}},
  diamond = {name = "Diamantový", items = {"mcl_tools:sword_diamond", "mcl_bows:bow", "mcl_bows:arrow 24", "mcl_core:apple 8", "mcl_core:cobble 32"},
    armor = {"mcl_armor:helmet_diamond", "mcl_armor:chestplate_diamond", "mcl_armor:leggings_diamond", "mcl_armor:boots_diamond"}},
  naked = {name = "Holé ruce", items = {"mcl_farming:bread 4"}, armor = {}},
}
local kits = {}
local function load_kits()
  kits = {}
  for k, v in pairs(DEFAULT_KITS) do kits[k] = v end
  local saved = jread(wp .. "/kc/kits.json", {})
  if type(saved) == "table" then for k, v in pairs(saved) do if type(v) == "table" and v.items then kits[k] = v end end end
end
load_kits()
local function save_custom_kit(id, kit)
  local saved = jread(wp .. "/kc/kits.json", {})
  saved[id] = kit
  jwrite(wp .. "/kc/kits.json", saved)
  load_kits()
end

local function clear_inventory(p)
  local inv = p:get_inventory()
  for lname, list in pairs(inv:get_lists()) do
    if lname == "main" or lname == "craft" or lname == "armor" or lname == "offhand" then
      for i = 1, #list do inv:set_stack(lname, i, ItemStack("")) end
    end
  end
end
local function give_kit(p, kit_id)
  local kit = kits[kit_id]
  if not kit then return end
  local inv = p:get_inventory()
  for _, it in ipairs(kit.items or {}) do
    local st = ItemStack(it)
    if core.registered_items[st:get_name()] then inv:add_item("main", st) else core.log("warning", "[kc_games] chybí předmět " .. it) end
  end
  for _, it in ipairs(kit.armor or {}) do
    local st = ItemStack(it)
    if core.registered_items[st:get_name()] then
      if mcl_armor and mcl_armor.equip then mcl_armor.equip(st, p) else inv:add_item("main", st) end
    else core.log("warning", "[kc_games] chybí brnění " .. it) end
  end
end
function G.give_kit(name, kit_id)
  local p = core.get_player_by_name(name)
  if p then give_kit(p, kit_id or cfg.kit) end
end

-- ------------------------------------------------------------------ stavba map
-- Mapy leží vysoko nad terénem (y = 230) daleko od středu světa; stavíme je kódem, takže jsou vždy čerstvé.
local ZONE = {x = 1500, y = 230, z = 1500}
local LOBBY = {x = ZONE.x, y = ZONE.y, z = ZONE.z}
local ARENA_C = {arena = {x = ZONE.x + 200, y = ZONE.y, z = ZONE.z}, sky = {x = ZONE.x + 400, y = ZONE.y, z = ZONE.z}, fort = {x = ZONE.x + 600, y = ZONE.y, z = ZONE.z}}
local MAPS = {
  arena = {name = "Kolosseum", desc = "Kruhová aréna se zmenšující se hranicí", radius = 40, void_y = ZONE.y - 30},
  sky = {name = "Nebeské ostrovy", desc = "Ostrovy nad propastí, kdo spadne, je venku", radius = 62, void_y = ZONE.y - 25},
  fort = {name = "Pevnost týmů", desc = "Dvě pevnosti, plocha mezi nimi a hranice", radius = 52, void_y = ZONE.y - 25},
}
local built = {}
local state = "idle"        -- idle | countdown | running | roundend | finished

local function in_zone(pos) return pos.x >= ZONE.x - 100 and pos.z >= ZONE.z - 100 and pos.x <= ZONE.x + 800 and pos.z <= ZONE.z + 300 end
G.in_zone = in_zone
function G.zone_rect() return {x1 = ZONE.x - 100, z1 = ZONE.z - 100, x2 = ZONE.x + 800, z2 = ZONE.z + 300} end
local function in_lobby(pos) return math.abs(pos.x - LOBBY.x) <= 26 and math.abs(pos.z - LOBBY.z) <= 26 and pos.y >= LOBBY.y - 6 and pos.y <= LOBBY.y + 16 end

local function place_loot_chest(pos, kind)
  local ch = node("mcl_chests:chest_small", "mcl_chests:chest")
  if ch == "air" then return end
  core.set_node(pos, {name = ch, param2 = 0})
  local inv = core.get_meta(pos):get_inventory()
  local pool = {
    {"mcl_tools:sword_iron", 1}, {"mcl_tools:sword_stone", 1}, {"mcl_bows:bow", 1}, {"mcl_bows:arrow", 12}, {"mcl_core:apple", 4}, {"mcl_farming:bread", 4},
    {"mcl_armor:chestplate_iron", 1}, {"mcl_armor:helmet_iron", 1}, {"mcl_armor:boots_iron", 1}, {"mcl_armor:leggings_iron", 1}, {"mcl_core:cobble", 32},
    {"mcl_core:apple_gold", 1}, {"mcl_tools:axe_iron", 1}, {"mcl_throwing:ender_pearl", 1}, {"mcl_potions:healing", 1}, {"mcl_shields:shield", 1},
  }
  local n = kind == "center" and 9 or 5
  for _ = 1, n do
    local e = pool[math.random(#pool)]
    local st = ItemStack({name = e[1], count = e[2]})
    if core.registered_items[e[1]] then inv:add_item("main", st) end
  end
end

local last_built = true
local function wait_built(cb, tries)
  tries = tries or 0
  if last_built or tries > 100 then cb() else after(0.3, function() wait_built(cb, tries + 1) end) end
end
local function with_area(c, rx, rz, y0, y1, fn)
  last_built = false
  local p1 = {x = c.x - rx, y = y0, z = c.z - rz}
  local p2 = {x = c.x + rx, y = y1, z = c.z + rz}
  core.emerge_area(p1, p2, function(_, _, remaining)
    if remaining > 0 then return end
    local vm = VoxelManip()
    local e1, e2 = vm:read_from_map(p1, p2)
    local area = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
    local data = vm:get_data()
    fn(vm, area, data)
    vm:set_data(data)
    vm:write_to_map(true)
    vm:update_map()
    last_built = true
  end)
end

local function build_lobby(done)
  local c = LOBBY
  local air = core.get_content_id("air")
  local stone = core.get_content_id(node("mcl_core:stonebrick", "mcl_core:stone"))
  local floor = core.get_content_id(node("mcl_core:quartz_block", "mcl_core:stonebrickcarved", "mcl_core:stonebrick"))
  local glass = core.get_content_id(node("mcl_core:glass"))
  local light = core.get_content_id(node("mcl_nether:glowstone", "mcl_core:glass"))
  with_area(c, 22, 22, c.y - 3, c.y + 12, function(vm, area, data)
    for z = c.z - 22, c.z + 22 do for y = c.y - 3, c.y + 12 do for x = c.x - 22, c.x + 22 do
      data[area:index(x, y, z)] = air
    end end end
    for z = c.z - 18, c.z + 18 do for x = c.x - 18, c.x + 18 do
      local d = math.sqrt((x - c.x) ^ 2 + (z - c.z) ^ 2)
      if d <= 18 then
        data[area:index(x, c.y - 1, z)] = (d > 16) and stone or floor
        data[area:index(x, c.y - 2, z)] = stone
        if d >= 17 and d <= 18 then
          for y = c.y, c.y + 1 do data[area:index(x, y, z)] = glass end
        end
      end
    end end
    for _, a in ipairs({0, 90, 180, 270}) do
      local x = c.x + math.floor(math.cos(math.rad(a)) * 15 + 0.5)
      local z = c.z + math.floor(math.sin(math.rad(a)) * 15 + 0.5)
      for y = c.y, c.y + 4 do data[area:index(x, y, z)] = stone end
      data[area:index(x, c.y + 5, z)] = light
    end
  end)
  wait_built(function() if done then done() end end)
end

local function build_arena(done)
  local c = ARENA_C.arena
  local R = MAPS.arena.radius
  local air = core.get_content_id("air")
  local brick = core.get_content_id(node("mcl_core:stonebrick", "mcl_core:stone"))
  local floor = core.get_content_id(node("mcl_core:sandstone", "mcl_core:stone"))
  local floor2 = core.get_content_id(node("mcl_core:redsandstone", "mcl_core:sandstone"))
  local pillar = core.get_content_id(node("mcl_core:stonebrickcarved", "mcl_core:stonebrick"))
  local light = core.get_content_id(node("mcl_nether:glowstone", "mcl_core:glass"))
  local rng = PcgRandom(4242)
  with_area(c, R + 6, R + 6, c.y - 4, c.y + 22, function(vm, area, data)
    for z = c.z - R - 6, c.z + R + 6 do for y = c.y - 4, c.y + 22 do for x = c.x - R - 6, c.x + R + 6 do
      data[area:index(x, y, z)] = air
    end end end
    for z = c.z - R - 2, c.z + R + 2 do for x = c.x - R - 2, c.x + R + 2 do
      local d = math.sqrt((x - c.x) ^ 2 + (z - c.z) ^ 2)
      if d <= R then
        data[area:index(x, c.y - 1, z)] = ((x + z) % 2 == 0) and floor or floor2
        data[area:index(x, c.y - 2, z)] = brick
        data[area:index(x, c.y - 3, z)] = brick
        if d < 7 then data[area:index(x, c.y, z)] = brick end
        if d < 4 then data[area:index(x, c.y + 1, z)] = brick end
      elseif d <= R + 2 then
        for y = c.y - 3, c.y + 14 do data[area:index(x, y, z)] = brick end
        if d <= R + 1 and (x + z) % 5 == 0 then data[area:index(x, c.y + 15, z)] = light end
      end
    end end
    for i = 1, 14 do
      local a = i * (2 * math.pi / 14)
      local r = 16 + (i % 3) * 7
      local px, pz = c.x + math.floor(math.cos(a) * r + 0.5), c.z + math.floor(math.sin(a) * r + 0.5)
      local h = 3 + (i % 4)
      for y = c.y, c.y + h do
        for dx = 0, 1 do for dz = 0, 1 do data[area:index(px + dx, y, pz + dz)] = pillar end end
      end
    end
  end)
  wait_built(function()
    place_loot_chest({x = c.x, y = c.y + 2, z = c.z}, "center")
    for i = 1, 8 do
      local a = (i - 0.5) * (2 * math.pi / 8)
      place_loot_chest({x = c.x + math.floor(math.cos(a) * 26 + 0.5), y = c.y, z = c.z + math.floor(math.sin(a) * 26 + 0.5)}, "side")
    end
    if done then done() end
  end)
end

local function build_sky(done)
  local c = ARENA_C.sky
  local R = MAPS.sky.radius
  local air = core.get_content_id("air")
  local grass = core.get_content_id(node("mcl_core:dirt_with_grass", "mcl_core:dirt"))
  local dirt = core.get_content_id(node("mcl_core:dirt", "mcl_core:stone"))
  local stone = core.get_content_id(node("mcl_core:stone"))
  local log = core.get_content_id(node("mcl_core:tree", "mcl_core:wood"))
  local leaves = core.get_content_id(node("mcl_core:leaves", "mcl_core:glass"))
  local function island(data, area, ix, iz, ir)
    for z = iz - ir, iz + ir do for x = ix - ir, ix + ir do
      local d = math.sqrt((x - ix) ^ 2 + (z - iz) ^ 2)
      if d <= ir then
        data[area:index(x, c.y - 1, z)] = grass
        data[area:index(x, c.y - 2, z)] = dirt
        if d <= ir - 1.5 then data[area:index(x, c.y - 3, z)] = dirt end
        if d <= ir - 3 then data[area:index(x, c.y - 4, z)] = stone end
        if d <= ir - 5 then data[area:index(x, c.y - 5, z)] = stone end
      end
    end end
  end
  with_area(c, R + 8, R + 8, c.y - 8, c.y + 14, function(vm, area, data)
    for z = c.z - R - 8, c.z + R + 8 do for y = c.y - 8, c.y + 14 do for x = c.x - R - 8, c.x + R + 8 do
      data[area:index(x, y, z)] = air
    end end end
    island(data, area, c.x, c.z, 13)
    for i = 1, 8 do
      local a = (i - 1) * (2 * math.pi / 8)
      island(data, area, c.x + math.floor(math.cos(a) * 44 + 0.5), c.z + math.floor(math.sin(a) * 44 + 0.5), 6)
    end
    -- stromy ve středu a na ostrovech
    local function tree(x, z)
      for y = c.y, c.y + 4 do data[area:index(x, y, z)] = log end
      for dx = -2, 2 do for dz = -2, 2 do for dy = 3, 5 do
        if math.abs(dx) + math.abs(dz) + (dy - 3) < 4 and data[area:index(x + dx, c.y + dy, z + dz)] == air then data[area:index(x + dx, c.y + dy, z + dz)] = leaves end
      end end end
    end
    tree(c.x + 6, c.z + 5); tree(c.x - 7, c.z - 4)
  end)
  wait_built(function()
    place_loot_chest({x = c.x, y = c.y, z = c.z}, "center")
    for i = 1, 8 do
      local a = (i - 1) * (2 * math.pi / 8)
      place_loot_chest({x = c.x + math.floor(math.cos(a) * 44 + 0.5), y = c.y, z = c.z + math.floor(math.sin(a) * 44 + 0.5)}, "side")
    end
    if done then done() end
  end)
end

local function build_fort(done)
  local c = ARENA_C.fort
  local air = core.get_content_id("air")
  local grass = core.get_content_id(node("mcl_core:dirt_with_grass", "mcl_core:dirt"))
  local dirt = core.get_content_id(node("mcl_core:dirt", "mcl_core:stone"))
  local brick = core.get_content_id(node("mcl_core:stonebrick", "mcl_core:stone"))
  local red = core.get_content_id(node(TEAMS[1].clay, TEAMS[1].wool, "mcl_core:stonebrick"))
  local blue = core.get_content_id(node(TEAMS[2].clay, TEAMS[2].wool, "mcl_core:stonebrick"))
  local light = core.get_content_id(node("mcl_nether:glowstone", "mcl_core:glass"))
  local HX, HZ = 58, 34
  with_area(c, HX + 4, HZ + 4, c.y - 4, c.y + 16, function(vm, area, data)
    for z = c.z - HZ - 4, c.z + HZ + 4 do for y = c.y - 4, c.y + 16 do for x = c.x - HX - 4, c.x + HX + 4 do
      data[area:index(x, y, z)] = air
    end end end
    for z = c.z - HZ, c.z + HZ do for x = c.x - HX, c.x + HX do
      data[area:index(x, c.y - 1, z)] = grass
      data[area:index(x, c.y - 2, z)] = dirt
      data[area:index(x, c.y - 3, z)] = dirt
      if x == c.x - HX or x == c.x + HX or z == c.z - HZ or z == c.z + HZ then
        for y = c.y, c.y + 5 do data[area:index(x, y, z)] = brick end
      end
    end end
    local function fort(fx, mat)
      for z = c.z - 12, c.z + 12 do for x = fx - 10, fx + 10 do
        local edge = (x == fx - 10 or x == fx + 10 or z == c.z - 12 or z == c.z + 12)
        data[area:index(x, c.y - 1, z)] = mat
        if edge then
          for y = c.y, c.y + 6 do
            if not (y <= c.y + 2 and ((x == fx - 10 or x == fx + 10) and math.abs(z - c.z) <= 1)) then data[area:index(x, y, z)] = mat end
          end
          data[area:index(x, c.y + 7, z)] = (x + z) % 2 == 0 and mat or air
        end
      end end
      data[area:index(fx, c.y + 6, c.z)] = light
    end
    fort(c.x - 42, red)
    fort(c.x + 42, blue)
    -- zdi uprostřed jako krytí
    for _, p in ipairs({{-8, -12}, {8, 12}, {0, 0}, {-14, 14}, {14, -14}, {0, 22}, {0, -22}}) do
      for dx = -2, 2 do for dy = 0, 2 do data[area:index(c.x + p[1] + dx, c.y + dy, c.z + p[2])] = brick end end
    end
  end)
  wait_built(function()
    place_loot_chest({x = c.x - 42, y = c.y, z = c.z - 6}, "side")
    place_loot_chest({x = c.x + 42, y = c.y, z = c.z + 6}, "side")
    place_loot_chest({x = c.x, y = c.y + 1, z = c.z}, "center")
    if done then done() end
  end)
end

local BUILDERS = {arena = build_arena, sky = build_sky, fort = build_fort}
-- fronta stavebních úloh: vždy běží jen jedna (lobby i mapy), s hlídačem proti zaseknutí
local jobs, job_running = {}, false
local function run_jobs()
  if job_running then return end
  local j = table.remove(jobs, 1)
  if not j then return end
  job_running = true
  local finished = false
  local function fin()
    if finished then return end
    finished = true; job_running = false
    collectgarbage() -- uvolní VoxelManip data po stavbě
    if j.done then local ok, e = pcall(j.done); if not ok then logerr("build_done", e) end end
    run_jobs()
  end
  after(120, fin)
  local ok, e = pcall(j.fn, fin)
  if not ok then logerr("build", e); fin() end
end
local function enqueue_job(fn, done) jobs[#jobs + 1] = {fn = fn, done = done}; run_jobs() end
local function build_map(id, done)
  enqueue_job(BUILDERS[id], function() built[id] = true; if done then done() end end)
end
function G.build_all()
  if state ~= "idle" then return false end
  enqueue_job(build_lobby)
  build_map("arena")
  build_map("sky")
  build_map("fort")
  enqueue_job(function(fin)
    S:set_string("maps_built", "1")
    say_all(gmsg("Mapy a lobby jsou připraveny."))
    fin()
  end)
  return true
end

-- ------------------------------------------------------------------ spawn body
local function lobby_spawn() return {x = LOBBY.x + 0.5, y = LOBBY.y, z = LOBBY.z + 0.5} end
local function spawn_points(arena, mode, nteams)
  local c = ARENA_C[arena]
  local pts = {}
  if arena == "fort" then
    local tx = {c.x - 42, c.x + 42}
    for team = 1, 2 do
      for i = 1, 16 do
        pts[#pts + 1] = {team = team, pos = {x = tx[team] + (i % 4) * 2 - 3 + 0.5, y = c.y, z = c.z + math.floor((i - 1) / 4) * 2 - 3 + 0.5}}
      end
    end
  elseif arena == "sky" then
    for i = 1, 8 do
      local a = (i - 1) * (2 * math.pi / 8)
      pts[#pts + 1] = {team = ((i - 1) % math.max(1, nteams)) + 1, pos = {x = c.x + math.cos(a) * 44 + 0.5, y = c.y, z = c.z + math.sin(a) * 44 + 0.5}, island = i}
    end
  else
    for i = 1, 24 do
      local a = (i - 1) * (2 * math.pi / 24)
      pts[#pts + 1] = {team = math.floor((i - 1) / (24 / math.max(1, nteams))) + 1, pos = {x = c.x + math.cos(a) * 31 + 0.5, y = c.y, z = c.z + math.sin(a) * 31 + 0.5}}
    end
  end
  return pts, c
end

-- ------------------------------------------------------------------ hra
local queue = {}            -- jméno -> true (v lobby čekají na hru)
local P = {}                -- jméno -> {team=index, alive, kills, deaths, inplay}
local saved_inv = {}        -- jméno -> uložený inventář a stav před hrou (ukládá se na disk, přežije restart)
local game = {round = 0, rounds = 3, scores = {}, team_scores = {}, teams = {}, t0 = 0, round_t0 = 0, border_r = 0, winner = nil, last = nil, countdown = 0}
local last_hit = {}
local lb = jread(wp .. "/kc/pvp_board.json", {})
if type(lb) ~= "table" then lb = {} end
local function lb_entry(n) lb[n] = lb[n] or {wins = 0, kills = 0, deaths = 0, games = 0}; return lb[n] end
local function lb_save() jwrite(wp .. "/kc/pvp_board.json", lb) end
local hud_ids = {}
local ghosts_persist = {}
local SAVE_PATH = wp .. "/kc/saved_inv.dat"
local function persist()
  pcall(core.safe_file_write, SAVE_PATH, core.serialize({inv = saved_inv, ghosts = ghosts_persist or {}}))
end
do
  local f = io.open(SAVE_PATH, "r")
  if f then
    local t = core.deserialize(f:read("*a"))
    f:close()
    if type(t) == "table" then saved_inv = t.inv or {}; ghosts_persist = t.ghosts or {} end
  end
end
local ghosts = {}           -- jméno -> {privs=..., attached=...}
local test_hooks = {}

local function now() return core.get_gametime() end
local function round_elapsed()
  local ref = game.paused and (game.pause_t0 or now()) or now()
  return ref - (game.round_t0 or ref) - (game.paused_total or 0)
end
local function is_staff(n)
  return core.check_player_privs(n, {server = true}) or core.check_player_privs(n, {kick = true}) or core.check_player_privs(n, {ban = true})
end
local function participants() local t = {} for n, d in pairs(P) do if d.inplay then t[#t + 1] = n end end table.sort(t) return t end
local function alive_list()
  local t = {}
  for n, d in pairs(P) do if d.inplay and d.alive then t[#t + 1] = n end end
  table.sort(t)
  return t
end
local function team_obj(idx) return game.teams[idx] end

-- HUD
local function hud_set(p, text)
  local n = p:get_player_name()
  if hud_ids[n] then p:hud_change(hud_ids[n], "text", text)
  else
    hud_ids[n] = p:hud_add({type = "text", position = {x = 0.5, y = 0}, offset = {x = 0, y = 36}, text = text, number = 0xFFFFFF, alignment = {x = 0, y = 0}, z_index = 100, size = {x = 2, y = 2}})
  end
end
local function hud_clear(p)
  local n = p:get_player_name()
  if hud_ids[n] then p:hud_remove(hud_ids[n]); hud_ids[n] = nil end
end
local flash_ids = {}
local function flash(p, text, secs)
  local n = p:get_player_name()
  if flash_ids[n] then p:hud_remove(flash_ids[n]) end
  local id = p:hud_add({type = "text", position = {x = 0.5, y = 0.3}, text = text, number = 0xFFD23F, alignment = {x = 0, y = 0}, z_index = 101, size = {x = 4, y = 4}})
  flash_ids[n] = id
  after(secs or 2.5, function()
    local pp = core.get_player_by_name(n)
    if pp and flash_ids[n] == id then pp:hud_remove(id); flash_ids[n] = nil end
  end)
end
local function flash_all(text, secs, only_play)
  for _, p in ipairs(core.get_connected_players()) do
    local n = p:get_player_name()
    if not only_play or (P[n] and P[n].inplay) or queue[n] then flash(p, text, secs) end
  end
end

-- inventář a stav
local function get_gm(p)
  if mcl_gamemode and mcl_gamemode.get_gamemode then
    local ok, g = pcall(mcl_gamemode.get_gamemode, p)
    if ok then return g end
  end
end
local function set_gm(p, g)
  if g and mcl_gamemode and mcl_gamemode.set_gamemode then pcall(mcl_gamemode.set_gamemode, p, g) end
end
local function force_survival(p)
  if get_gm(p) ~= "survival" then set_gm(p, "survival") end
end
local function save_state(p)
  local n = p:get_player_name()
  if saved_inv[n] then force_survival(p); return end
  local inv = p:get_inventory()
  local lists = {}
  for lname, list in pairs(inv:get_lists()) do
    if lname == "main" or lname == "craft" or lname == "armor" or lname == "offhand" then
      local t = {}
      for i = 1, #list do t[i] = list[i]:to_string() end
      lists[lname] = t
    end
  end
  saved_inv[n] = {lists = lists, pos = p:get_pos(), hp = p:get_hp(), gm = get_gm(p)}
  persist()
  force_survival(p)
end
local function restore_state(p)
  local n = p:get_player_name()
  local s = saved_inv[n]
  if not s then return end
  local inv = p:get_inventory()
  for lname, t in pairs(s.lists or {}) do
    for i = 1, inv:get_size(lname) do inv:set_stack(lname, i, ItemStack(t[i] or "")) end
  end
  if mcl_armor and mcl_armor.update then pcall(mcl_armor.update, p) end
  p:set_hp(math.max(1, s.hp or 20))
  if s.gm then set_gm(p, s.gm) end
  saved_inv[n] = nil
  persist()
end

local function frozen(p, on)
  if playerphysics then
    if on then
      playerphysics.add_physics_factor(p, "speed", "kc_freeze", 0)
      playerphysics.add_physics_factor(p, "jump", "kc_freeze", 0)
    else
      playerphysics.remove_physics_factor(p, "speed", "kc_freeze")
      playerphysics.remove_physics_factor(p, "jump", "kc_freeze")
    end
  else
    p:set_physics_override({speed = on and 0 or 1, jump = on and 0 or 1})
  end
end

local function ghost_on(p, keep_attach)
  local n = p:get_player_name()
  if not ghosts[n] then
    local orig = ghosts_persist[n]
    if not orig then
      local pr = core.get_player_privs(n)
      orig = {fly = pr.fly, noclip = pr.noclip, fast = pr.fast, interact = pr.interact}
      ghosts_persist[n] = orig
      persist()
    end
    ghosts[n] = orig
    local pr = core.get_player_privs(n)
    pr.fly = true; pr.noclip = true; pr.fast = true; pr.interact = nil
    core.set_player_privs(n, pr)
    if playerphysics then playerphysics.add_physics_factor(p, "gravity", "kc_ghost", 0) end
  end
  p:set_properties({is_visible = false, pointable = false, makes_footstep_sound = false})
  p:set_nametag_attributes({text = " "})
  p:set_armor_groups({immortal = 1})
end
local function spec_detach(p)
  if p:get_attach() then p:set_detach() end
end
local function ghost_off(p)
  local n = p:get_player_name()
  spec_detach(p)
  local g = ghosts[n] or ghosts_persist[n]
  if g then
    local cur = core.get_player_privs(n)
    cur.fly, cur.noclip, cur.fast, cur.interact = g.fly, g.noclip, g.fast, g.interact
    core.set_player_privs(n, cur)
    if playerphysics then playerphysics.remove_physics_factor(p, "gravity", "kc_ghost") end
    ghosts[n] = nil
    ghosts_persist[n] = nil
    persist()
  end
  p:set_properties({is_visible = true, pointable = true, makes_footstep_sound = true})
  p:set_armor_groups({fleshy = 100})
  apply_nametag(p)
end

local function goto_lobby(p)
  local sp = lobby_spawn()
  p:set_pos({x = sp.x + math.random(-6, 6), y = sp.y + 0.5, z = sp.z + math.random(-6, 6)})
end

-- Poškození: PvP jen mezi soupeři ve hře; v lobby nic; v survivalu podle nastavení.
local function is_player_obj(o) return o and o.is_player and o:is_player() end
local function damage_rule(obj, damage, reason)
  if not is_player_obj(obj) then return damage end
  local vn = obj:get_player_name()
  local pos = obj:get_pos()
  local vp = P[vn]
  if ghosts[vn] then return 0 end
  if game.paused and vp and vp.inplay then return 0 end
  if in_zone(pos) and not (vp and vp.inplay and state == "running") then return 0 end
  if state == "countdown" and vp and vp.inplay then return 0 end
  if state == "roundend" and vp and vp.inplay then return 0 end
  local src = reason and reason.source
  if is_player_obj(src) then
    local an = src:get_player_name()
    if an ~= vn then
      local a, v = P[an], P[vn]
      if a and a.inplay and a.alive and v and v.inplay and v.alive and state == "running" then
        if game.mode == "teams" and a.team == v.team and not cfg.friendly_fire then return 0 end
        last_hit[vn] = {name = an, t = now()}
        return damage
      end
      if (a and a.inplay or false) ~= (v and v.inplay or false) then return 0 end
      if not cfg.survival_pvp then return 0 end
      local ta, tv = team_of[an], team_of[vn]
      if ta and ta == tv and not cfg.friendly_fire then return 0 end
    end
  end
  return damage
end
if core.global_exists("mcl_damage") then
  mcl_damage.register_modifier(function(obj, damage, reason)
    local ok, r = pcall(damage_rule, obj, damage, reason)
    if ok and type(r) == "number" then return r end
    if not ok then logerr("damage_modifier", r) end
    return damage
  end, 1000)
end

-- Ochrana lobby a arény: mimo běžící kolo se v zóně nesmí kopat ani stavět (výjimka: učitel s právem server).
local orig_is_protected = core.is_protected
core.is_protected = function(pos, name)
  local ok, res = pcall(function()
    if pos and in_zone(pos) then
      if name and name ~= "" and core.check_player_privs(name, {server = true}) then return false end
      if in_lobby(pos) or state ~= "running" then return true end
    end
    return false
  end)
  if ok and res then return true end
  return orig_is_protected(pos, name)
end

-- ------------------------------------------------------------------ čtení stavu pro web
local function status_table()
  local pl = {}
  for _, n in ipairs(participants()) do
    local d = P[n]
    local p = core.get_player_by_name(n)
    local pos = p and p:get_pos()
    pl[#pl + 1] = {name = n, team = (d.team and game.teams[d.team]) and TEAMS[game.teams[d.team].tidx].id or nil, alive = d.alive, kills = d.kills,
      x = pos and math.floor(pos.x) or nil, z = pos and math.floor(pos.z) or nil, hp = p and p:get_hp() or 0}
  end
  local q = {}
  for n in pairs(queue) do q[#q + 1] = n end
  table.sort(q)
  local board = {}
  for n, e in pairs(lb) do board[#board + 1] = {name = n, wins = e.wins, kills = e.kills, deaths = e.deaths, games = e.games} end
  table.sort(board, function(a, b) if a.wins ~= b.wins then return a.wins > b.wins end return a.kills > b.kills end)
  while #board > 20 do table.remove(board) end
  local teams = {}
  for i, t in ipairs(game.teams) do
    local def = TEAMS[t.tidx]
    local members = {}
    for _, n in ipairs(participants()) do if P[n].team == i then members[#members + 1] = n end end
    local alive = 0
    for _, n in ipairs(members) do if P[n].alive then alive = alive + 1 end end
    teams[#teams + 1] = {id = def.id, name = def.name, color = def.color, members = members, alive = alive, score = game.team_scores[i] or 0}
  end
  local ar = (state ~= "idle" and game.arena) or cfg.arena
  local info = MAPS[ar]
  local c = ARENA_C[ar]
  local tl = 0
  if state == "running" then tl = math.max(0, cfg.round_time - round_elapsed()) end
  local sorted_scores = {}
  for n, v in pairs(game.scores) do sorted_scores[#sorted_scores + 1] = {name = n, wins = v} end
  table.sort(sorted_scores, function(a, b) return a.wins > b.wins end)
  local team_defs = {}
  for _, t in ipairs(TEAMS) do team_defs[#team_defs + 1] = {id = t.id, name = t.name, color = t.color} end
  local team_list = {}
  for n, t in pairs(team_of) do team_list[n] = t end
  return {
    state = state, mode = cfg.mode, arena = ar, paused = game.paused and true or false, round_time = cfg.round_time, arena_name = info and info.name, kit = cfg.kit, kit_name = kits[cfg.kit] and kits[cfg.kit].name,
    round = game.round, rounds = game.rounds, time_left = math.floor(tl), countdown = math.max(0, math.ceil(game.countdown or 0)),
    border_r = math.floor(game.border_r or 0), border_r0 = info and info.radius or 0, center = {x = c and c.x or 0, z = c and c.z or 0},
    alive = alive_list(), players = pl, teams = teams, queue = q, board = board, winner = game.winner, last = game.last, scores = sorted_scores,
    cfg = cfg, maps = {arena = MAPS.arena.name, sky = MAPS.sky.name, fort = MAPS.fort.name}, maps_built = S:get_string("maps_built") == "1",
    kits = (function() local t = {} for id, k in pairs(kits) do t[#t + 1] = {id = id, name = k.name, items = k.items, armor = k.armor} end table.sort(t, function(a, b) return a.id < b.id end) return t end)(),
    team_defs = team_defs, team_assign = team_list,
  }
end
-- game.json se zapisuje jen při změně a nejvýše jednou za 2 s
local last_json, last_w, status_pending = "", -1e9, false
local function write_status(force)
  local t = core.get_us_time() / 1e6
  if not force and t - last_w < 2 then status_pending = true; return end
  status_pending = false
  local ok, tb = pcall(status_table)
  if not ok then logerr("status", tb); return end
  local ok2, js = pcall(core.write_json, tb)
  if not ok2 or not js then return end
  last_w = t
  if js == last_json then return end
  last_json = js
  pcall(core.safe_file_write, wp .. "/kc/game.json", js)
end
local function write_status_pending() if status_pending then write_status() end end
function G.status() return status_table() end

-- ------------------------------------------------------------------ průběh kola
local function game_arena() return game.arena or cfg.arena end
local function cleanup_items(arena)
  local c, m = ARENA_C[arena], MAPS[arena]
  if not c or not m then return end
  local r = m.radius + 20
  for _, o in ipairs(core.get_objects_inside_radius(c, r + 10)) do
    if not is_player_obj(o) then
      local le = o:get_luaentity()
      if le and (le.name == "__builtin:item" or le._is_arrow) then o:remove() end
    end
  end
end

-- jména, kterých se týká úklid na konci hry: ve hře nebo s uloženým stavem
local function active_names()
  local t = {}
  for n, d in pairs(P) do if d.inplay or saved_inv[n] then t[#t + 1] = n end end
  table.sort(t)
  return t
end
local function return_players(names)
  for _, n in ipairs(names) do
    local p = core.get_player_by_name(n)
    if p then
      frozen(p, false); ghost_off(p); hud_clear(p)
      restore_state(p)
      goto_lobby(p)
      apply_nametag(p)
      queue[n] = true
    end
  end
end

local function end_game(reason)
  state = "finished"
  game.paused = false
  local names = active_names()
  local winner_text
  if game.mode == "teams" then
    local best, bi, cnt = 0, nil, 0
    for i, sc in pairs(game.team_scores) do if sc > best then best, bi, cnt = sc, i, 1 elseif sc == best and sc > 0 then cnt = cnt + 1 end end
    if bi and cnt == 1 and game.teams[bi] then winner_text = TEAMS[game.teams[bi].tidx].name .. " tým" end
  else
    local best, bn, cnt = 0, nil, 0
    for n, sc in pairs(game.scores) do if sc > best then best, bn, cnt = sc, n, 1 elseif sc == best and sc > 0 then cnt = cnt + 1 end end
    winner_text = (cnt == 1) and bn or nil
  end
  game.winner = winner_text or "remíza"
  say_all(gmsg("Hra skončila. Vítěz: " .. core.colorize("#7ee787", game.winner) .. (reason and (" (" .. reason .. ")") or "")))
  -- do žebříčku jen skuteční účastníci hry
  for n, d in pairs(P) do
    if d.participated then
      local e = lb_entry(n)
      e.games = e.games + 1
      e.kills = e.kills + (d.kills or 0)
      e.deaths = e.deaths + (d.deaths or 0)
      local tobj = d.team and game.teams[d.team]
      local won = (game.mode == "teams" and winner_text and tobj and (TEAMS[tobj.tidx].name .. " tým") == winner_text) or (game.mode ~= "teams" and winner_text == n)
      if won then e.wins = e.wins + 1 end
    end
  end
  lb_save()
  write_status()
  local gid, arena = game.id, game_arena()
  after(6, function()
    if game.id ~= gid or state ~= "finished" then return end
    return_players(names)
    P = {}
    cleanup_items(arena)
    state = "idle"
    write_status()
  end)
end

local function finish_round(winner_name, winner_team, force_reason)
  if state ~= "running" then return end
  state = "roundend"
  local label
  if game.mode == "teams" then
    if winner_team and game.teams[winner_team] then
      game.team_scores[winner_team] = (game.team_scores[winner_team] or 0) + 1
      label = TEAMS[game.teams[winner_team].tidx].name .. " tým"
    else
      label = "nikdo (remíza)"
    end
  else
    if winner_name then game.scores[winner_name] = (game.scores[winner_name] or 0) + 1 end
    label = winner_name or "nikdo (remíza)"
  end
  game.last = label
  say_all(gmsg("Kolo " .. game.round .. "/" .. game.rounds .. " vyhrává " .. core.colorize("#7ee787", label) .. (force_reason and (" (" .. force_reason .. ")") or "")))
  flash_all("Kolo vyhrává: " .. label, 4, true)
  write_status()
  local gid2 = game.id
  after(6, function()
    if state ~= "roundend" or game.id ~= gid2 then return end
    local need = math.floor(game.rounds / 2) + 1
    local best = 0
    if game.mode == "teams" then for _, s in pairs(game.team_scores) do best = math.max(best, s) end
    else for _, s in pairs(game.scores) do best = math.max(best, s) end end
    if game.round >= game.rounds or best >= need then end_game() else G.start_round() end
  end)
end

local function check_round_end(force_reason)
  if state ~= "running" or game.paused then return end
  local alive = alive_list()
  local winner_name, winner_team
  if game.mode == "teams" then
    local teams_alive = {}
    for _, n in ipairs(alive) do teams_alive[P[n].team] = true end
    local cnt = 0
    for t in pairs(teams_alive) do cnt = cnt + 1; winner_team = t end
    if cnt > 1 and not force_reason then return end
    if cnt > 1 then winner_team = nil end
  else
    if #alive > 1 and not force_reason then return end
    if #alive == 1 then winner_name = alive[1] end
  end
  finish_round(winner_name, winner_team, force_reason)
end

local function eliminate(name, reason)
  local d = P[name]
  if not d or not d.alive or not d.inplay then return end
  d.alive = false
  d.deaths = (d.deaths or 0) + 1
  local lh = last_hit[name]
  local killer
  if lh and now() - lh.t <= 12 and P[lh.name] and P[lh.name].inplay then
    killer = lh.name
    P[killer].kills = (P[killer].kills or 0) + 1
  end
  last_hit[name] = nil
  local msg = name .. (killer and (" byl poražen hráčem " .. killer) or (" vypadl" .. (reason and (" (" .. reason .. ")") or "")))
  local left = #alive_list()
  for _, n in ipairs(participants()) do say(n, gmsg(msg .. ". Zbývá " .. left .. ".")) end
  check_round_end()
  write_status()
end
G.eliminate = eliminate

-- Vyřazení hráče bez smrtelné obrazovky: místo smrti se z něj stane duch nad arénou. Idempotentní.
local function knock_out(name, reason)
  local p = core.get_player_by_name(name)
  local d = P[name]
  if not p or not d or not d.alive or not d.inplay then return end
  eliminate(name, reason)
  local c = ARENA_C[game_arena()]
  if not c then return end
  ghost_on(p)
  p:set_hp(20)
  p:set_pos({x = c.x, y = c.y + 18, z = c.z})
  say(name, gmsg("Vypadl jsi. Jako duch můžeš sledovat ostatní: /spec (další hráč), /spec jméno."))
end
G.knock_out = knock_out
reg("register_on_player_hpchange", function(p, hp_change, reason)
  if hp_change >= 0 then return hp_change end
  local n = p:get_player_name()
  local d = P[n]
  local playing = d and d.inplay and state == "running"
  if playing and game.paused then return 0 end
  if not ghosts[n] and not playing and in_zone(p:get_pos()) then return 0 end -- lobby je bezpečné
  if playing and d.alive and p:get_hp() + hp_change <= 0 then
    after(0, knock_out, n, reason and reason.type)
    return 0
  end
  return hp_change
end, true)

reg("register_on_dieplayer", function(p)
  local n = p:get_player_name()
  if P[n] and P[n].inplay and state == "running" then eliminate(n) end
end)
reg("register_on_respawnplayer", function(p)
  local n = p:get_player_name()
  if P[n] and P[n].inplay and not P[n].alive then
    local c = ARENA_C[game_arena()]
    if c then
      ghost_on(p)
      p:set_pos({x = c.x, y = c.y + 18, z = c.z})
      after(0.3, function()
        local pp = core.get_player_by_name(n)
        if pp then
          pp:set_hp(20)
          say(n, gmsg("Jsi duch. Sleduj hráče příkazem /spec (další hráč) nebo /spec jméno."))
        end
      end)
      return true
    end
  end
  if in_zone(p:get_pos()) and state ~= "running" then
    goto_lobby(p)
    return true
  end
end)

local function ingame_nametag(p, n, d)
  local tdef = d.team and game.teams[d.team]
  d.tidx = game.mode == "teams" and d.team or nil
  if game.mode == "teams" and tdef then
    local col = core.colorspec_to_table(TEAMS[tdef.tidx].color)
    p:set_nametag_attributes({text = n, color = {a = 255, r = col.r, g = col.g, b = col.b}})
  end
end
-- společná příprava hráče na kolo: výbava, hp, pozice, zmrazení
local function prep_player(p, n, d, pos, freeze)
  ghost_off(p)
  d.alive = true
  spec_detach(p)
  clear_inventory(p)
  give_kit(p, cfg.kit)
  p:set_hp(20)
  if mcl_hunger and mcl_hunger.set_hunger then pcall(mcl_hunger.set_hunger, p, 20) end
  p:set_pos({x = pos.x, y = pos.y + 0.6, z = pos.z})
  frozen(p, freeze and true or false)
  ingame_nametag(p, n, d)
end
local function place_player(n, d, freeze)
  local p = core.get_player_by_name(n)
  if not p then return false end
  local pts = spawn_points(game_arena(), game.mode, #game.teams)
  local cands = {}
  for _, pt in ipairs(pts) do if game.mode ~= "teams" or pt.team == d.team then cands[#cands + 1] = pt end end
  if #cands == 0 then cands = pts end
  local pt = cands[math.random(#cands)]
  prep_player(p, n, d, pt.pos, freeze)
  return true
end

function G.start_round()
  if #participants() < 1 then G.stop("nikdo nehraje"); return end
  game.round = game.round + 1
  last_hit = {}
  game.paused = false; game.paused_total = 0; game.setup_done = false
  local arena = game_arena()
  local gid3 = game.id
  state = "countdown"
  game.countdown = (game.round == 1) and cfg.countdown or 6
  game.border_r = MAPS[arena].radius
  write_status()
  build_map(arena, function()
    if game.id ~= gid3 or state ~= "countdown" then return end
    cleanup_items(arena)
    local pts = spawn_points(arena, game.mode, #game.teams)
    local names = participants()
    local used = {}
    local kcount = 0
    for _, n in ipairs(names) do
      local p = core.get_player_by_name(n)
      local d = P[n]
      if p and d then
        kcount = kcount + 1
        local choice
        for i, pt in ipairs(pts) do
          if not used[i] and ((game.mode ~= "teams") or pt.team == d.team) then choice = i; break end
        end
        if not choice then for i in ipairs(pts) do if not used[i] then choice = i; break end end end
        choice = choice or (((kcount - 1) % #pts) + 1)
        used[choice] = true
        prep_player(p, n, d, pts[choice].pos, true)
      end
    end
    game.setup_done = true
    if #participants() == 0 then G.stop("nikdo nehraje"); return end
    -- odpočet
    local function tick()
      if state ~= "countdown" or game.id ~= gid3 then return end
      game.countdown = game.countdown - 1
      if game.countdown <= 0 then
        state = "running"
        game.round_t0 = now()
        game.paused_total = 0
        for _, n in ipairs(participants()) do
          local p = core.get_player_by_name(n)
          if p then frozen(p, false); flash(p, "BOJ!", 1.5) end
        end
        say_all(gmsg("Kolo " .. game.round .. "/" .. game.rounds .. " začalo!"))
        write_status()
        return
      end
      for _, n in ipairs(participants()) do
        local p = core.get_player_by_name(n)
        if p then flash(p, tostring(math.ceil(game.countdown)), 0.9); hud_set(p, "Kolo " .. game.round .. "/" .. game.rounds .. " · start za " .. math.ceil(game.countdown)) end
      end
      after(1, tick)
    end
    for _, n in ipairs(participants()) do
      local p = core.get_player_by_name(n)
      if p then flash(p, tostring(math.ceil(game.countdown)), 0.9) end
    end
    after(1, tick)
  end)
end

local function make_teams(n_players)
  game.teams = {}
  local nt = (game.mode == "teams") and math.max(2, math.min(4, cfg.teams)) or 0
  if cfg.arena == "fort" and nt > 0 then nt = 2 end
  for i = 1, nt do game.teams[i] = {tidx = i} end
  game.team_scores = {}
  return nt
end

function G.start(opts)
  if state ~= "idle" then return false, "Hra už běží" end
  if opts then
    for k, v in pairs(opts) do if DEFAULT_CFG[k] ~= nil and k ~= "survival_pvp" then cfg[k] = v end end
    save_cfg()
  end
  if not MAPS[cfg.arena] then return false, "Neznámá mapa" end
  local names = {}
  for n in pairs(queue) do if core.get_player_by_name(n) then names[#names + 1] = n end end
  table.sort(names)
  if #names < cfg.min_players or #names == 0 then
    say_all(gmsg("Nedostatek hráčů (" .. #names .. "/" .. cfg.min_players .. "). Připoj se příkazem /hry."))
    return false, "Málo hráčů"
  end
  game = {id = (game.id or 0) + 1, arena = cfg.arena, round = 0, rounds = cfg.rounds, scores = {}, team_scores = {}, teams = {}, mode = cfg.mode,
    t0 = now(), round_t0 = now(), paused = false, paused_total = 0, border_r = 0, winner = nil, last = nil, countdown = 0}
  P = {}
  local nt = make_teams(#names)
  local counts = {}
  for i = 1, nt do counts[i] = 0 end
  local pending = {}
  for _, n in ipairs(names) do
    local assigned
    if nt > 0 and team_of[n] then
      for i = 1, nt do if TEAMS[i].id == team_of[n] then assigned = i end end
    end
    if assigned then counts[assigned] = counts[assigned] + 1; P[n] = {team = assigned, inplay = true, alive = true, kills = 0, deaths = 0, participated = true}
    else pending[#pending + 1] = n end
  end
  for i = #pending, 2, -1 do local j = math.random(i); pending[i], pending[j] = pending[j], pending[i] end
  for _, n in ipairs(pending) do
    local ti
    if nt > 0 then
      local mn
      for i = 1, nt do if not mn or counts[i] < mn then mn = counts[i]; ti = i end end
      counts[ti] = counts[ti] + 1
    end
    P[n] = {team = ti, inplay = true, alive = true, kills = 0, deaths = 0, participated = true}
  end
  for _, n in ipairs(names) do
    local p = core.get_player_by_name(n)
    if p then save_state(p); queue[n] = nil end
  end
  say_all(gmsg("Hra začíná: " .. MAPS[cfg.arena].name .. ", " .. (cfg.mode == "teams" and "týmy" or "všichni proti všem") .. ", výbava " .. (kits[cfg.kit] and kits[cfg.kit].name or cfg.kit) .. ", kol: " .. cfg.rounds))
  G.start_round()
  return true
end

function G.stop(reason)
  if state == "idle" then return false end
  local names = active_names()
  state = "finished"
  game.winner = "zrušeno"
  game.paused = false
  game.id = (game.id or 0) + 1 -- zneplatní rozpracované odpočty a časovače
  say_all(gmsg("Hra byla ukončena" .. (reason and (": " .. reason) or ".")))
  return_players(names)
  local arena = game_arena()
  P = {}
  cleanup_items(arena)
  state = "idle"
  write_status()
  return true
end

-- ------------------------------------------------------------------ lobby / příkazy
function G.join(name)
  local p = core.get_player_by_name(name)
  if not p then return false end
  if P[name] and P[name].inplay then return false end
  if state == "running" or state == "countdown" or state == "roundend" then
    say(name, gmsg("Hra právě probíhá. Můžeš sledovat příkazem /spec."))
  end
  save_state(p) -- uloží původní stav a vynutí survival
  queue[name] = true
  goto_lobby(p)
  say(name, gmsg("Jsi v lobby. Čekáš na začátek hry (/hry)."))
  write_status()
  return true
end
function G.leave(name)
  queue[name] = nil
  local p = core.get_player_by_name(name)
  if P[name] and P[name].inplay and state ~= "idle" then
    eliminate(name, "odešel")
  end
  P[name] = nil
  if p then
    ghost_off(p); frozen(p, false); hud_clear(p)
    if saved_inv[name] then restore_state(p) end
    local target = (kc_survival_spawn and kc_survival_spawn()) or (mcl_spawn and mcl_spawn.get_world_spawn_pos and mcl_spawn.get_world_spawn_pos()) or {x = 0, y = 30, z = 0}
    p:set_pos(target)
  end
  write_status()
end

core.register_chatcommand("lobby", {description = "Přesun do lobby miniher", func = function(n) G.join(n); return true end})
core.register_chatcommand("survival", {description = "Návrat do světa (survival)", func = function(n)
  local p = core.get_player_by_name(n)
  if not (p and (queue[n] or saved_inv[n] or in_zone(p:get_pos()))) then return false, "Nejsi v lobby ani v minihře." end
  G.leave(n); return true, "Zpět ve světě."
end})
core.register_chatcommand("hry", {
  description = "Menu miniher",
  func = function(n)
    local st = status_table()
    local fs = "formspec_version[4]size[9,7.2]bgcolor[#202428;true]label[0.4,0.6;Minihry KomenskyCraft]"
    fs = fs .. "label[0.4,1.3;Stav: " .. core.formspec_escape(st.state) .. "  ·  mapa: " .. core.formspec_escape(st.arena_name or "-") .. "  ·  kol: " .. st.rounds .. "]"
    fs = fs .. "label[0.4,1.9;V lobby čeká: " .. #st.queue .. " (min. " .. cfg.min_players .. ")  ·  živí: " .. #st.alive .. "]"
    fs = fs .. "button[0.4,2.6;4,0.9;join;Připojit se do lobby]button[4.6,2.6;4,0.9;leave;Zpět do světa]"
    if cfg.mode == "teams" then
      fs = fs .. "label[0.4,3.9;Tým:]"
      local x = 1.6
      for i = 1, math.max(2, math.min(4, cfg.teams)) do
        fs = fs .. "button[" .. x .. ",3.55;1.6,0.8;team_" .. TEAMS[i].id .. ";" .. TEAMS[i].name .. "]"
        x = x + 1.7
      end
    end
    fs = fs .. "button[0.4,4.8;4,0.9;spec;Sledovat jako duch]button[4.6,4.8;4,0.9;close;Zavřít]"
    if is_staff(n) then
      fs = fs .. "label[0.4,6.0;Učitel:]dropdown[1.6,5.7;2.6,0.7;gmode;Všichni proti všem,Týmy;" .. (cfg.mode == "teams" and 2 or 1) .. "]"
      fs = fs .. "dropdown[4.3,5.7;2.2,0.7;garena;Kolosseum,Nebeské ostrovy,Pevnost týmů;" .. ((cfg.arena == "sky" and 2) or (cfg.arena == "fort" and 3) or 1) .. "]"
      fs = fs .. "button[6.6,5.65;2,0.8;gstart;Spustit všem]button[6.6,6.5;2,0.6;gstop;Ukončit]"
    end
    fs = fs .. "label[0.4,6.3;Tvůj tým: " .. core.formspec_escape((TEAM_BY_ID[team_of[n] or ""] or {name = "žádný"}).name) .. "]"
    core.show_formspec(n, "kc_games:menu", fs)
    return true
  end,
})
reg("register_on_player_receive_fields", function(p, form, fields)
  if form ~= "kc_games:menu" then return end
  local n = p:get_player_name()
  if fields.join then G.join(n) elseif fields.leave then G.leave(n) elseif fields.spec then core.chat_send_player(n, "Použij /spec") end
  if is_staff(n) and fields.gstart then
    local a = {everyone = true, mode = (fields.gmode == "Týmy") and "teams" or "ffa"}
    a.arena = ({["Kolosseum"] = "arena", ["Nebeské ostrovy"] = "sky", ["Pevnost týmů"] = "fort"})[fields.garena or ""] or cfg.arena
    if a.arena == "fort" then a.mode = "teams" end
    CMD.game_start(a)
  elseif is_staff(n) and fields.gstop then G.stop("učitel " .. n) end
  for _, t in ipairs(TEAMS) do if fields["team_" .. t.id] then G.set_team(n, t.id); say(n, gmsg("Jsi v týmu " .. t.name)) end end
end)
core.register_chatcommand("tym", {
  params = "[červený|modrý|zelený|žlutý|none]", description = "Výběr týmu",
  func = function(n, param)
    local map = {["červený"] = "red", cerveny = "red", red = "red", ["modrý"] = "blue", modry = "blue", blue = "blue", ["zelený"] = "green", zeleny = "green", green = "green", ["žlutý"] = "yellow", zluty = "yellow", yellow = "yellow", none = "none", zadny = "none"}
    local id = map[(param or ""):lower()]
    if not id then return false, "Použití: /tym červený|modrý|zelený|žlutý|none" end
    G.set_team(n, id)
    return true, id == "none" and "Opustil jsi tým." or ("Jsi v týmu " .. TEAM_BY_ID[id].name)
  end,
})
core.register_chatcommand("t", {
  params = "<zpráva>", description = "Týmový chat",
  func = function(n, param)
    local t = team_of[n]
    if not t then return false, "Nejsi v žádném týmu (/tym)." end
    for _, p in ipairs(core.get_connected_players()) do
      local pn = p:get_player_name()
      if team_of[pn] == t then say(pn, core.colorize(TEAM_BY_ID[t].color, "[Tým] " .. n .. ": ") .. param) end
    end
    return true
  end,
})
-- sledování
local function spec_targets(me)
  local t = {}
  for _, p in ipairs(core.get_connected_players()) do
    local n = p:get_player_name()
    if n ~= me and not ghosts[n] then t[#t + 1] = n end
  end
  table.sort(t)
  return t
end
local spec_idx = {}
local function can_spec(n)
  if ghosts[n] then return true end
  if P[n] and P[n].inplay and P[n].alive then return false end
  return core.check_player_privs(n, {server = true}) or core.check_player_privs(n, {kick = true}) or (P[n] and P[n].inplay) or queue[n]
end
core.register_chatcommand("spec", {
  params = "[jméno|off]", description = "Sleduj hráče jako duch (vypadlí hráči a učitel)",
  func = function(n, param)
    local p = core.get_player_by_name(n)
    if not p then return false end
    if P[n] and P[n].inplay and P[n].alive and state ~= "idle" then return false, "Nejdřív musíš vypadnout z kola." end
    if not can_spec(n) then return false, "Sledovat mohou vypadlí hráči a učitel." end
    if param == "off" then
      if P[n] and P[n].inplay and state ~= "idle" then spec_detach(p); return true, "Sledování vypnuto (zůstáváš duchem do konce kola)." end
      spec_detach(p); ghost_off(p)
      return true, "Duch vypnut."
    end
    ghost_on(p)
    local target
    local list = spec_targets(n)
    if param and param ~= "" then
      target = core.get_player_by_name(param)
      if not target or ghosts[param] then return false, "Hráč nenalezen." end
    else
      if #list == 0 then return false, "Není koho sledovat." end
      spec_idx[n] = ((spec_idx[n] or 0) % #list) + 1
      target = core.get_player_by_name(list[spec_idx[n]])
    end
    if target:get_player_name() == n or target:get_attach() == p then return false, "Sám sebe sledovat nelze." end
    spec_detach(p)
    p:set_attach(target, "", {x = 0, y = 8, z = -14}, {x = 20, y = 0, z = 0})
    return true, "Sleduješ " .. target:get_player_name() .. ". /spec = další hráč, /spec off = konec."
  end,
})
core.register_chatcommand("duch", {
  params = "[off]", description = "Neviditelný létající duch (učitel)", privs = {server = true},
  func = function(n, param)
    local p = core.get_player_by_name(n)
    if param == "off" then spec_detach(p); ghost_off(p); return true, "Duch vypnut." end
    ghost_on(p); return true, "Jsi duch (létání: K, noclip: H). /spec jméno pro sledování."
  end,
})

-- ------------------------------------------------------------------ smyčka (hranice, čas, HUD, stav) – jeden globalstep 1× za sekundu
local acc, wacc = 0, 0
local function tick_second()
  -- bezpečnost lobby: kdo spadne pod zónu, vrací se do lobby (O(n) přes hráče)
  for _, p in ipairs(core.get_connected_players()) do
    local n = p:get_player_name()
    local pos = p:get_pos()
    if pos.y < ZONE.y - 45 and in_zone(pos) and not ghosts[n] and not (P[n] and P[n].inplay and P[n].alive and state == "running") then
      goto_lobby(p)
    end
  end
  -- hra bez dostatku hráčů se ukončí
  if state == "countdown" or state == "running" or state == "roundend" then
    local np = #participants()
    if np == 0 or np < (cfg.min_players or 2) then
      G.stop(np == 0 and "nikdo nehraje" or "málo hráčů")
      return
    end
  end
  if state == "running" then
    local info = MAPS[game_arena()]
    local c = ARENA_C[game_arena()]
    local alive = alive_list()
    if game.paused then
      for _, n in ipairs(alive) do
        local p = core.get_player_by_name(n)
        if p then hud_set(p, "PAUZA · živí " .. #alive) end
      end
    else
      local el = round_elapsed()
      local rmax, rmin = info.radius, 6
      if cfg.border and el > cfg.grace then
        local f = math.min(1, (el - cfg.grace) / math.max(1, cfg.shrink))
        game.border_r = rmax - (rmax - rmin) * f
      else
        game.border_r = rmax
      end
      local tl = math.max(0, cfg.round_time - el)
      local hud = string.format("Kolo %d/%d · živí %d · hranice %d · %d:%02d", game.round, game.rounds, #alive, math.floor(game.border_r), math.floor(tl / 60), math.floor(tl % 60))
      for _, n in ipairs(alive) do
        local p = core.get_player_by_name(n)
        if p then
          local pos = p:get_pos()
          local d = math.sqrt((pos.x - c.x) ^ 2 + (pos.z - c.z) ^ 2)
          local outside = cfg.border and d > game.border_r + 1
          if pos.y < info.void_y then
            knock_out(n, "propast")
          elseif outside then
            local hp = p:get_hp()
            if mcl_util and mcl_util.deal_damage then mcl_util.deal_damage(p, 2, {type = "out_of_world"}) else p:set_hp(hp - 2) end
            say(n, core.colorize("#ff5555", "Jsi mimo hranici! Vrať se do středu."))
          end
          hud_set(p, hud)
          -- hranice: částicový kruh kolem hráče
          if cfg.border then
            local ang = math.atan2(pos.z - c.z, pos.x - c.x)
            for k = -3, 3 do
              local a = ang + k * 0.05
              core.add_particle({pos = {x = c.x + math.cos(a) * game.border_r, y = pos.y + 1 + math.random() * 2, z = c.z + math.sin(a) * game.border_r},
                velocity = {x = 0, y = 0.5, z = 0}, expirationtime = 1.2, size = 4, texture = "mcl_particles_bubble.png^[colorize:#ff3030:200", glow = 14, playername = n})
            end
          end
        end
      end
      if state == "running" then
        if el >= cfg.round_time then check_round_end("vypršel čas") else check_round_end() end
      end
    end
    write_status()
  elseif state == "countdown" or state == "roundend" then
    write_status()
  elseif wacc >= 5 then
    write_status()
  end
  if wacc >= 5 then wacc = 0 end
  write_status_pending()
end
reg("register_globalstep", function(dt)
  acc = acc + dt
  wacc = wacc + dt
  if acc < 1 then return end
  acc = 0
  tick_second()
end)

reg("register_on_shutdown", function()
  for _, p in ipairs(core.get_connected_players()) do pcall(ghost_off, p) end
end)
reg("register_on_leaveplayer", function(p)
  local n = p:get_player_name()
  queue[n] = nil
  hud_ids[n] = nil
  flash_ids[n] = nil
  last_hit[n] = nil
  spec_idx[n] = nil
  manual_frozen[n] = nil
  ghost_off(p)
  if P[n] and P[n].inplay then
    if state == "running" then eliminate(n, "odpojil se") end
    P[n].inplay = false
  end
  -- inventář odpojeného hráče zůstává uložený a vrátí se při dalším vstupu
end)
reg("register_on_joinplayer", function(p)
  local n = p:get_player_name()
  apply_nametag(p)
  after(1, function()
    local pp = core.get_player_by_name(n)
    if not pp then return end
    if ghosts_persist[n] and not (P[n] and P[n].inplay) then ghost_off(pp) end
    if state == "idle" and not queue[n] and not saved_inv[n] and in_zone(pp:get_pos()) then
      local t = (kc_survival_spawn and kc_survival_spawn()) or {x = 0, y = 30, z = 0}
      pp:set_pos(t)
    end
  end)
  local ss = saved_inv[n]
  if ss and not (P[n] and P[n].inplay) then
    after(1, function()
      local pp = core.get_player_by_name(n)
      if pp then
        ghost_off(pp); frozen(pp, false); restore_state(pp)
        if ss.pos then pp:set_pos(ss.pos) end
      end
    end)
  end
  after(2, function()
    local pp = core.get_player_by_name(n)
    if pp and ghosts[n] == nil then pp:set_armor_groups({fleshy = 100}); pp:set_properties({is_visible = true, pointable = true}) end
  end)
end)

-- ------------------------------------------------------------------ pomocné funkce pro kc_core (cíle příkazů, stav)
function G.is_ingame(n) local d = P[n]; return (d and d.inplay and state ~= "idle") and true or false end
function G.get_team(n)
  local d = P[n]
  if d and d.inplay and state ~= "idle" and game.mode == "teams" and d.team and game.teams[d.team] then return TEAMS[game.teams[d.team].tidx].id end
  return team_of[n]
end
function G.player_info(n)
  local d = P[n]
  local ing = (d and d.inplay and state ~= "idle") and true or false
  return {team = G.get_team(n), ingame = ing, alive = (ing and d.alive) and true or false}
end
function G.set_survival_pvp(b) cfg.survival_pvp = b and true or false; save_cfg() end

-- automatický start: opakuje se každých 20 s, dokud je cfg.auto zapnuto
local auto_on = false
local function auto_tick()
  if not cfg.auto then auto_on = false; return end
  if state == "idle" then
    local c = 0
    for n in pairs(queue) do if core.get_player_by_name(n) then c = c + 1 end end
    if c > 0 and c >= (cfg.min_players or 2) then G.start() end
  end
  after(20, auto_tick)
end
local function ensure_auto()
  if cfg.auto and not auto_on then auto_on = true; after(20, auto_tick) end
end

-- ------------------------------------------------------------------ příkazy z administrace (volá kc_core)
-- Každý handler vrací ok(bool), msg(česky).
local LIMITS = {rounds = {1, 15}, teams = {2, 4}, min_players = {1, 60}, countdown = {0, 120}, grace = {0, 3600}, shrink = {5, 3600}, round_time = {30, 7200}}
local function apply_cfg_key(k, v)
  if DEFAULT_CFG[k] == nil then return false end
  if type(DEFAULT_CFG[k]) == "number" then
    v = tonumber(v) or DEFAULT_CFG[k]
    local l = LIMITS[k]
    if l then v = math.max(l[1], math.min(l[2], math.floor(v))) end
  elseif type(DEFAULT_CFG[k]) == "boolean" then v = tobool(v) end
  cfg[k] = v
  return true
end
local function ingame_state() return state == "countdown" or state == "running" or state == "roundend" end
local function resolve(a, dflt)
  if kc_core and kc_core.resolve_targets then return kc_core.resolve_targets(a, dflt) end
  return {}, {missing = {}, requested = 0}
end
local function miss(info) return (kc_core and kc_core.miss_text) and kc_core.miss_text(info) or "" end

function CMD.game_cfg(a)
  if state ~= "idle" then return false, "Hra běží; použij game_cfg_live." end
  for k, v in pairs(a) do
    if k ~= "cmd" and k ~= "id" and k ~= "survival_pvp" then apply_cfg_key(k, v) end
  end
  if not MAPS[cfg.arena] then cfg.arena = DEFAULT_CFG.arena end
  if cfg.mode ~= "teams" then cfg.mode = "ffa" end
  if not kits[cfg.kit] then cfg.kit = DEFAULT_CFG.kit end
  save_cfg()
  ensure_auto()
  return true, "Nastavení hry uloženo."
end
function CMD.game_cfg_live(a)
  local changed = {}
  for _, k in ipairs({"border", "grace", "shrink", "round_time", "friendly_fire", "rounds"}) do
    if a[k] ~= nil then apply_cfg_key(k, a[k]); changed[#changed + 1] = k .. "=" .. tostring(cfg[k]) end
  end
  if #changed == 0 then return false, "Žádná změna (border, grace, shrink, round_time, friendly_fire, rounds)." end
  if ingame_state() and a.rounds ~= nil then game.rounds = cfg.rounds end
  save_cfg()
  return true, "Změněno za běhu: " .. table.concat(changed, ", ")
end
-- Spuštění pro všechny: online hráči (kromě učitelů, pokud není include_staff) se automaticky dají do hry
function CMD.game_start(a)
  a = a or {}
  if state ~= "idle" then return false, "Hra už běží (stav: " .. state .. "). Nejdřív ji ukonči." end
  CMD.game_cfg(a)
  if not MAPS[cfg.arena] then return false, "Neznámá mapa." end
  local set = {}
  for n in pairs(queue) do if core.get_player_by_name(n) then set[n] = true end end
  local to_join = {}
  if a.everyone ~= false then
    for _, p in ipairs(core.get_connected_players()) do
      local n = p:get_player_name()
      if (a.include_staff or not is_staff(n)) and not (P[n] and P[n].inplay) then set[n] = true; if not queue[n] then to_join[#to_join + 1] = n end end
    end
  end
  local cnt = 0
  for _ in pairs(set) do cnt = cnt + 1 end
  if cnt < cfg.min_players or cnt == 0 then return false, "Málo hráčů (" .. cnt .. "/" .. cfg.min_players .. ")." end
  for _, n in ipairs(to_join) do G.join(n) end
  after(1.5, function()
    local ok, err = G.start()
    if not ok and err then say_all(gmsg("Hru nelze spustit: " .. tostring(err))) end
  end)
  return true, "Hra se spouští: " .. cnt .. " hráčů, mapa " .. MAPS[cfg.arena].name .. "."
end
function CMD.game_stop()
  if state == "idle" then return false, "Žádná hra neběží." end
  G.stop("učitel")
  return true, "Hra ukončena."
end
function CMD.game_join_all(a)
  local c = 0
  for _, p in ipairs(core.get_connected_players()) do
    local n = p:get_player_name()
    if not is_staff(n) or a.include_staff then if G.join(n) then c = c + 1 end end
  end
  return true, "Do lobby: " .. c .. " hráčů."
end
function CMD.game_join(a)
  if not a.name then return false, "Chybí jméno." end
  if not G.join(a.name) then return false, "Hráč není online nebo už hraje." end
  return true, a.name .. " je v lobby."
end
function CMD.game_leave(a)
  if not a.name then return false, "Chybí jméno." end
  G.leave(a.name); return true, a.name .. " opustil lobby/hru."
end
function CMD.game_leave_all()
  local names = {}
  for n in pairs(queue) do names[#names + 1] = n end
  for _, n in ipairs(names) do G.leave(n) end
  return true, "Z lobby odesláno: " .. #names .. " hráčů."
end
function CMD.team_set(a)
  if not a.name then return false, "Chybí jméno." end
  if not G.set_team(a.name, a.team or "none") then return false, "Neznámý tým „" .. tostring(a.team) .. "“." end
  return true, a.name .. " → tým " .. tostring(a.team or "žádný") .. "."
end
function CMD.team_auto(a)
  local nt = math.max(2, math.min(4, tonumber(a.teams) or cfg.teams))
  local names = {}
  for _, p in ipairs(core.get_connected_players()) do
    local n = p:get_player_name()
    if not is_staff(n) or a.include_staff then names[#names + 1] = n end
  end
  for i = #names, 2, -1 do local j = math.random(i); names[i], names[j] = names[j], names[i] end
  for i, n in ipairs(names) do G.set_team(n, TEAMS[((i - 1) % nt) + 1].id) end
  return true, #names .. " hráčů rozděleno do " .. nt .. " týmů."
end
function CMD.team_clear()
  local c = 0
  for n in pairs(team_of) do team_of[n] = nil; c = c + 1; local p = core.get_player_by_name(n); if p then apply_nametag(p) end end
  save_teams()
  return true, "Týmy zrušeny (" .. c .. ")."
end
function CMD.kit_give(a)
  local kit = a.kit or cfg.kit
  if not kits[kit] then return false, "Neznámá výbava „" .. tostring(kit) .. "“." end
  local list, info = resolve(a, true)
  if #list == 0 then return false, "Žádný hráč nenalezen" .. miss(info) end
  for _, p in ipairs(list) do
    if tobool(a.clear) then clear_inventory(p) end
    give_kit(p, kit)
  end
  return true, "Výbava „" .. (kits[kit].name or kit) .. "“ dána: " .. #list .. " hráčů" .. miss(info)
end
function CMD.kit_save(a)
  -- pozor: "id" nese hostitel jako id příkazu; id výbavy proto preferuje kit / kit_id
  local kid = a.kit or a.kit_id or a.id
  if not kid or not a.items then return false, "Chybí id nebo položky výbavy." end
  local items, armor = {}, {}
  for _, l in ipairs(a.items) do items[#items + 1] = tostring(l) end
  for _, l in ipairs(a.armor or {}) do armor[#armor + 1] = tostring(l) end
  local id = tostring(kid):gsub("[^%w_]", "")
  if id == "" then return false, "Neplatné id výbavy." end
  save_custom_kit(id, {name = a.name or id, items = items, armor = armor})
  return true, "Výbava „" .. (a.name or id) .. "“ uložena."
end
function CMD.kit_delete(a)
  local id = tostring(a.kit or a.id or "")
  if id == "" then return false, "Chybí id výbavy." end
  if DEFAULT_KITS[id] then return false, "Vestavěnou výbavu „" .. id .. "“ nelze smazat." end
  local saved = jread(wp .. "/kc/kits.json", {})
  if type(saved) ~= "table" or not saved[id] then return false, "Vlastní výbava „" .. id .. "“ neexistuje." end
  saved[id] = nil
  jwrite(wp .. "/kc/kits.json", saved)
  load_kits()
  if cfg.kit == id then cfg.kit = DEFAULT_CFG.kit; save_cfg() end
  return true, "Výbava „" .. id .. "“ smazána."
end
function CMD.freeze(a)
  local list, info = resolve(a)
  if #list == 0 then return false, "Hráč nenalezen" .. miss(info) end
  for _, p in ipairs(list) do manual_frozen[p:get_player_name()] = true; frozen(p, true) end
  return true, "Zmrazeno: " .. #list .. " hráčů" .. miss(info)
end
function CMD.unfreeze(a)
  local list, info = resolve(a)
  if #list == 0 then return false, "Hráč nenalezen" .. miss(info) end
  local c = 0
  for _, p in ipairs(list) do
    local n = p:get_player_name()
    manual_frozen[n] = nil
    -- hráče, který je právě zmrazený odpočtem nebo pauzou, neodmrazujeme
    local d = P[n]
    if not (d and d.inplay and (state == "countdown" or (state == "running" and game.paused))) then frozen(p, false); c = c + 1 end
  end
  return true, "Odmrazeno: " .. c .. " hráčů" .. miss(info)
end
function CMD.build_maps()
  if state ~= "idle" then return false, "Mapy lze stavět, jen když neběží hra." end
  G.build_all()
  return true, "Stavba lobby a map zahájena."
end
function CMD.tp_lobby(a)
  local list, info = resolve(a)
  if #list == 0 then return false, "Hráč nenalezen" .. miss(info) end
  for _, p in ipairs(list) do goto_lobby(p) end
  return true, "Do lobby přesunuto: " .. #list .. miss(info)
end
function CMD.spec(a)
  local p = core.get_player_by_name(a.name or "")
  if not p then return false, "Hráč není online." end
  if a.target and a.target ~= "" then
    local t = core.get_player_by_name(a.target)
    if not t or t:get_player_name() == p:get_player_name() then return false, "Cíl sledování není online." end
    ghost_on(p); spec_detach(p)
    p:set_attach(t, "", {x = 0, y = 8, z = -14}, {x = 20, y = 0, z = 0})
    return true, a.name .. " sleduje " .. a.target .. "."
  end
  ghost_on(p)
  return true, a.name .. " je duch."
end
function CMD.spec_off(a)
  local p = core.get_player_by_name(a.name or "")
  if not p then return false, "Hráč není online." end
  spec_detach(p); ghost_off(p)
  return true, "Duch vypnut."
end

-- pauza a řízení kola
local function do_pause()
  game.paused = true
  game.pause_t0 = now()
  for _, n in ipairs(alive_list()) do local p = core.get_player_by_name(n); if p then frozen(p, true) end end
end
local function do_resume()
  game.paused_total = (game.paused_total or 0) + (now() - (game.pause_t0 or now()))
  game.paused = false
  for _, n in ipairs(participants()) do
    local p = core.get_player_by_name(n)
    if p then frozen(p, false); if P[n].alive then flash(p, "Pokračujeme!", 1.5) end end
  end
end
function CMD.game_pause()
  if state ~= "running" then return false, "Hra neběží (pauza je možná jen během kola)." end
  if game.paused then return false, "Hra už je pozastavena." end
  do_pause()
  say_all(gmsg("Hra je pozastavena učitelem."))
  return true, "Hra pozastavena."
end
function CMD.game_resume()
  if state ~= "running" or not game.paused then return false, "Hra není pozastavena." end
  do_resume()
  say_all(gmsg("Hra pokračuje."))
  return true, "Hra pokračuje."
end
function CMD.round_skip(a)
  if state ~= "running" then return false, "Kolo neběží." end
  local w = tostring(a.winner or "")
  local wn, wt
  if w == "" then
  elseif w:sub(1, 5) == "team:" then
    if game.mode ~= "teams" then return false, "Hra není týmová." end
    local id = w:sub(6)
    for i, t in ipairs(game.teams) do if TEAMS[t.tidx].id == id then wt = i end end
    if not wt then return false, "Tým „" .. id .. "“ ve hře není." end
  else
    local d = P[w]
    if not (d and d.inplay) then return false, "Hráč „" .. w .. "“ ve hře není." end
    if game.mode == "teams" then wt = d.team else wn = w end
  end
  if game.paused then do_resume() end
  finish_round(wn, wt, "rozhodl učitel")
  return true, "Kolo přeskočeno" .. (w ~= "" and (", vítěz: " .. w) or " (remíza).")
end
function CMD.round_restart()
  if state ~= "countdown" and state ~= "running" then return false, "Restart kola je možný jen v odpočtu nebo během kola." end
  if game.paused then do_resume() end
  game.id = (game.id or 0) + 1
  game.round = math.max(0, game.round - 1)
  G.start_round()
  return true, "Kolo se restartuje."
end
function CMD.player_add(a)
  if not ingame_state() then return false, "Žádná hra neběží (použij game_join)." end
  local n = tostring(a.name or "")
  local p = core.get_player_by_name(n)
  if not p then return false, "Hráč „" .. n .. "“ není online." end
  if P[n] and P[n].inplay then return false, "Hráč už ve hře je." end
  local team
  if game.mode == "teams" then
    local id = a.team
    if id and id ~= "" then
      for i, t in ipairs(game.teams) do if TEAMS[t.tidx].id == id then team = i end end
      if not team then return false, "Tým „" .. tostring(id) .. "“ ve hře není." end
    else
      local cnt = {}
      for i = 1, #game.teams do cnt[i] = 0 end
      for _, m in ipairs(participants()) do local t = P[m].team; if t and cnt[t] then cnt[t] = cnt[t] + 1 end end
      local mn
      for i = 1, #game.teams do if not mn or cnt[i] < mn then mn = cnt[i]; team = i end end
    end
  end
  queue[n] = nil
  save_state(p)
  P[n] = {team = team, inplay = true, alive = true, kills = 0, deaths = 0, participated = true}
  if game.setup_done and state ~= "roundend" then place_player(n, P[n], state == "countdown") end
  write_status()
  return true, n .. " přidán do hry."
end
function CMD.player_remove(a)
  local n = tostring(a.name or "")
  local d = P[n]
  if not (d and d.inplay) then return false, "Hráč „" .. n .. "“ ve hře není." end
  if state == "running" then eliminate(n, "odstraněn učitelem") end
  P[n] = nil
  local p = core.get_player_by_name(n)
  if p then
    frozen(p, false); ghost_off(p); hud_clear(p)
    restore_state(p); goto_lobby(p); apply_nametag(p)
    queue[n] = true
  end
  write_status()
  return true, n .. " odebrán ze hry (je v lobby)."
end
function CMD.player_revive(a)
  local n = tostring(a.name or "")
  local d = P[n]
  if state ~= "running" then return false, "Oživit lze jen během kola." end
  if not (d and d.inplay) then return false, "Hráč „" .. n .. "“ ve hře není." end
  if d.alive then return false, "Hráč žije." end
  if not core.get_player_by_name(n) then return false, "Hráč není online." end
  place_player(n, d, game.paused and true or false)
  write_status()
  return true, n .. " oživen."
end
function CMD.team_move(a)
  local n, id = tostring(a.name or ""), tostring(a.team or "")
  if id ~= "none" and not TEAM_BY_ID[id] then return false, "Neznámý tým „" .. id .. "“." end
  local d = P[n]
  if d and d.inplay and game.mode == "teams" and ingame_state() then
    local idx
    for i, t in ipairs(game.teams) do if TEAMS[t.tidx].id == id then idx = i end end
    if not idx then return false, "Tým „" .. id .. "“ ve hře není." end
    d.team = idx
    G.set_team(n, id)
    local p = core.get_player_by_name(n)
    if p then ingame_nametag(p, n, d) end
    if state == "running" then check_round_end() end
    write_status()
    return true, n .. " přesunut do týmu " .. id .. " (i ve hře)."
  end
  G.set_team(n, id)
  return true, n .. " → tým " .. id .. "."
end

function G.command(a)
  local h = CMD[a.cmd]
  if not h then return false end
  local ok, r1, r2 = pcall(h, a)
  if not ok then
    logerr("cmd_" .. tostring(a.cmd), r1)
    return true, false, "Chyba: " .. tostring(r1)
  end
  if r1 == nil then r1 = true end
  write_status()
  return true, r1 and true or false, r2 or (r1 and "Hotovo." or "Nepovedlo se.")
end

-- test (jen simulace)
function G.test_state() return state, P, game end
function G.test_hit(attacker, victim, dmg)
  local a, v = core.get_player_by_name(attacker), core.get_player_by_name(victim)
  if a and v then v:punch(a, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = dmg or 8}}, {x = 0, y = 0, z = 1}) end
end

-- první start: postavit lobby a mapy (jednou)
after(12, function()
  if S:get_string("maps_built") ~= "1" then
    core.log("action", "[kc_games] stavím lobby a mapy")
    G.build_all()
  end
end)
ensure_auto()
write_status(true)
core.log("action", "[kc_games] načteno")
