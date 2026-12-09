-- Aktivita robotů: těžba, stavění, boj s moby, chat, výpočty craftingu, truhly. Spouští se, je-li kc_test_activity = 1.
local wp = core.get_worldpath()
local rng = PcgRandom(os.time() + 7)
local counters = {dig = 0, place = 0, fight = 0, chat = 0, craft = 0, chest = 0}
local OFFS = {{0, -1, 0}, {1, 0, 0}, {-1, 0, 0}, {0, 0, 1}, {0, 0, -1}, {1, -1, 0}, {0, 1, 2}}

local function is_bot(p) return p:get_player_name():find("^Bot") end
local function in_zone(p) return kc_games and kc_games.in_zone and kc_games.in_zone(p:get_pos()) end

local function try_dig(p)
  local base = vector.round(p:get_pos())
  local o = OFFS[rng:next(1, #OFFS)]
  local pos = vector.add(base, {x = o[1], y = o[2], z = o[3]})
  local n = core.get_node_or_nil(pos)
  if not n or n.name == "air" or n.name:find("bedrock") then return end
  local d = core.registered_nodes[n.name]
  if not d or (d.groups and d.groups.unbreakable) or d.liquidtype ~= "none" then return end
  core.node_dig(pos, n, p)
  counters.dig = counters.dig + 1
end
local function try_place(p)
  local inv = p:get_inventory()
  if not inv:contains_item("main", "mcl_core:cobble") then inv:add_item("main", "mcl_core:cobble 64") end
  local base = vector.round(p:get_pos())
  local under = {x = base.x + rng:next(-2, 2), y = base.y - 1, z = base.z + rng:next(-2, 2)}
  local n = core.get_node_or_nil(under)
  local above = {x = under.x, y = under.y + 1, z = under.z}
  local a = core.get_node_or_nil(above)
  if not n or not a or a.name ~= "air" or n.name == "air" then return end
  core.item_place(ItemStack("mcl_core:cobble"), p, {type = "node", under = under, above = above})
  counters.place = counters.place + 1
end
local function try_fight(p)
  for _, o in ipairs(core.get_objects_inside_radius(p:get_pos(), 10)) do
    local le = (not o:is_player()) and o:get_luaentity()
    if le and le.is_mob then
      o:punch(p, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = 6}}, {x = 0, y = 0, z = 1})
      counters.fight = counters.fight + 1
      return
    end
  end
end
local function try_craft(p)
  local r = core.get_craft_result({method = "normal", width = 2, items = {"mcl_core:tree", "", "", ""}})
  counters.craft = counters.craft + 1
  return r
end
local function try_chest(p)
  local pos = vector.add(vector.round(p:get_pos()), {x = 2, y = 0, z = 2})
  local n = core.get_node_or_nil(pos)
  if not n or n.name ~= "air" then return end
  local ch = core.registered_nodes["mcl_chests:chest_small"] and "mcl_chests:chest_small" or "mcl_chests:chest"
  core.set_node(pos, {name = ch})
  local inv = core.get_meta(pos):get_inventory()
  if inv then for i = 1, 8 do inv:add_item("main", ItemStack("mcl_core:cobble " .. rng:next(1, 20))) end end
  counters.chest = counters.chest + 1
end

local acc = 0
core.register_globalstep(function(dt)
  acc = acc + dt
  if acc < 1 then return end
  acc = 0
  for _, p in ipairs(core.get_connected_players()) do
    if is_bot(p) and not in_zone(p) then
      local r = rng:next(1, 100)
      if r <= 35 then try_dig(p)
      elseif r <= 60 then try_place(p)
      elseif r <= 70 then try_fight(p)
      elseif r <= 75 then core.chat_send_all("<" .. p:get_player_name() .. "> ahoj, kopu a stavim")
      elseif r <= 85 then try_craft(p)
      elseif r <= 88 then try_chest(p) end
    end
  end
end)
local ca = 0
core.register_globalstep(function(dt)
  ca = ca + dt
  if ca < 10 then return end
  ca = 0
  local f = io.open(wp .. "/kc/activity.json", "w")
  if f then f:write(core.write_json(counters)); f:close() end
end)
core.log("action", "[kc_testbots] aktivita zapnuta")

-- Volitelně: uložení profilu Lua (kc_test_profile = true) po 4 minutách s hráči
if core.settings:get_bool("kc_test_profile", false) and core.registered_chatcommands["profiler"] then
  local done = false
  core.register_globalstep(function()
    if done or core.get_us_time() / 1e6 - (core.get_server_uptime and core.get_server_uptime() or 0) < 0 then return end
    if not done and core.get_server_uptime() > 330 and #core.get_connected_players() >= 20 then
      done = true
      local ok, msg = core.registered_chatcommands["profiler"].func("kcbot", "save txt")
      core.log("action", "[kc_testbots] profiler: " .. tostring(ok) .. " " .. tostring(msg))
      core.registered_chatcommands["profiler"].func("kcbot", "save json")
    end
  end)
end
