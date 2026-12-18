--!strict
-- Planes & Hangars: the hangars' map icons, the sign at a hangar that is for sale, and the
-- button that takes the player up into an airliner. Aircraft are bought in the SKYPORT app on the phone.

local core = require("hangar/core")
local config = require("hangar/config")
local catalog = require("hangar/catalog")
local places = require("hangar/places")
local store = require("hangar/store")
local orders = require("hangar/orders")
local garage = require("hangar/garage")
local parking = require("hangar/parking")
local GameUI = require("game_ui")
local Prompt = require("prompt_helpers")

local M = {}
local ladder: (string, number, number, number, boolean) -> ()

local SHOW = 15 -- metres from the spot where the sign is
local DIR = "planes_and_hangars/icons/"
local LOOKS = {
    sale = { image = "hangar_sale.png", shape = "bubble_mask.png", rim = 0xF2D2CE, size = 1.0 },
    owned = { image = "hangar_owned.png", shape = "disc_mask.png", rim = 0xFFFFFF, size = 1.0 },
    plane = { image = "plane.png", shape = "plane_mask.png", rim = 0x141416, size = 1.15 },
    heli = { image = "heli.png", shape = "heli_mask.png", rim = 0x141416, size = 1.15 },
} :: { [string]: any }

-- The game's own icon of an owned car: a style per owner, which brings the colour, the J or L and
-- when it shows. Its scripts put these pictures on it for a plane and a helicopter.
local OWNED = { j = 0x243F1DF5, l = 0x456F5453 } :: { [string]: number } -- blip_style_personal_vehicle_jason, _lucia
local PLANE, HELI = 0x41A03275, 0xFF3A999D -- blip_plane, blip_helicopter

type Blip = { id: number, look: string, x: number, y: number, at: number }
local styles: { [string]: number } = {} -- 0: not made, the game's plain icon is used
local blips: { [string]: Blip } = {}
local prompts: { [string]: number } = {}
local open_at: places.Hangar? = nil

local function style(look: string): number?
    local s = styles[look]
    if s == nil then
        s = 0
        local l = LOOKS[look]
        local ok, sprite, why = pcall(GameUI.map.sprite, "hangar_" .. look, { image = DIR .. l.image, shape = DIR .. l.shape,
            fit = "cover", rim = 0, rim_color = l.rim })
        if ok and type(sprite) == "number" then
            local ok2, st, why2 = pcall(GameUI.map.style, "hangar_" .. look, { sprite = sprite, size = l.size })
            if ok2 and type(st) == "number" then s = st else why = if ok2 then why2 else st end
        elseif not ok then
            why = sprite
        end
        if s == 0 then core.log("map icon " .. look .. " not made, a plain one is used: " .. tostring(why)) end
        styles[look] = s
    end
    return if s ~= 0 then s else nil
end

local function unblip(key: string)
    local b = blips[key]
    if b ~= nil and b.id ~= 0 then GameUI.remove_blip(b.id) end
    blips[key] = nil
end

-- The blue of the cars Jason and Lucia own, by the game's own name for it.
local BLUE = 0x5C0394D0
local function blip(key: string, look: string, text: string, x: number, y: number, z: number, own: { style: number, sprite: number }?)
    local b = blips[key]
    if b ~= nil and b.look == look .. text and core.flat(b.x, b.y, x, y) < 5 then
        -- still on the map? (looked at now and then: the game may drop one by itself)
        if core.now() < b.at then return end
        b.at = core.now() + (if b.id ~= 0 then 5 else 30)
        if b.id ~= 0 then
            local ok, bx, by = core.try("MAP::GET_BLIP_COORDS", "i32->v3", b.id)
            if not ok or bx ~= 0 or by ~= 0 then return end
            local ok2, there = core.try("MAP::DOES_BLIP_EXIST", "i32->b", b.id)
            if not ok2 or there ~= false then return end
            core.log("map icon of " .. text .. " was gone: made again")
        end
    end
    unblip(key)
    local id, why = GameUI.blip({ coords = { x = x, y = y, z = z }, text = text,
        style = if own ~= nil then own.style else style(look), sprite = if own ~= nil then own.sprite else nil,
        color = if own == nil and string.sub(key, 1, 8) == "aircraft" then BLUE else nil })
    blips[key] = { id = id or 0, look = look .. text, x = x, y = y, at = core.now() + (if id ~= nil then 5 else 30) } -- (id 0: not made, tried again later)
    if id == nil then core.log_once("blip " .. key, "map icon not made: " .. tostring(why)) end
end

local function close()
    if open_at ~= nil then
        open_at = nil
        GameUI.close_menu()
    end
end

local function offer(d: places.Hangar)
    open_at = d
    local ok, why = GameUI.menu({ "Buy " .. d.name .. " for " .. core.money(d.price), "Not now" }, {
        on_select = function(i: number)
            open_at = nil
            if i ~= 1 then return end
            local done, words = orders.buy_hangar(d)
            core.notice(if done then d.name .. " is yours" else d.name,
                if done then places.TAKES[d.tier] .. ". Buy them in the SKYPORT app on your phone." else words, 8)
        end,
        on_cancel = function() open_at = nil end,
    })
    if not ok then
        open_at = nil
        core.log("menu: " .. tostring(why))
    end
end

local function drop(id: string)
    local p = prompts[id]
    if p ~= nil then
        Prompt.remove(p)
        prompts[id] = nil
    end
end

-- The player's own destination, put on the icon as the map's SET DESTINATION does. The calls say
-- nothing back, so the game is asked a moment later, and a plain point is tried when it did not take.
type Way = { name: string, x: number, y: number, z: number, at: number, point: boolean }
local way: Way? = nil
function M.route(name: string, key: string, x: number, y: number, z: number): boolean
    local b = blips[key]
    local ok = b ~= nil and b.id ~= 0 and GameUI.map.destination.set_blip(b.id) == true
    local point = not ok
    if point then ok = GameUI.map.destination.set_coords({ x = x, y = y, z = z }) == true end
    way = if ok then { name = name, x = x, y = y, z = z, at = core.now() + 0.8, point = point } else nil
    return ok
end

local function check_way(px: number, py: number)
    local w = way
    if w == nil or core.now() < w.at then return end
    way = nil
    local at = GameUI.map.destination.get()
    if at ~= nil and core.flat(at.x, at.y, w.x, w.y) < 40 then
        core.log("waypoint set to " .. w.name .. (if w.point then " (a point)" else " (its icon)"))
    elseif not w.point then
        core.log("waypoint to the icon of " .. w.name .. " did not take: a point is tried")
        if GameUI.map.destination.set_coords({ x = w.x, y = w.y, z = w.z }) == true then
            w.point, w.at = true, core.now() + 0.8
            way = w
        end
    else
        core.log("waypoint to " .. w.name .. " did not take")
        if core.flat(px, py, w.x, w.y) > 100 then core.notice("Waypoint", "The map did not take it. Pick " .. w.name .. " on the map instead.", 6) end
    end
end

local next_blips = 0
local function map_icons(ped: string)
    local seen: { [string]: boolean } = {}
    for _, d in ipairs(places.HANGARS) do
        local mine = orders.mine(d)
        blip(d.id, if mine then "owned" else "sale", if mine then d.name else d.name .. ", for sale " .. core.money(d.price), d.x, d.y, d.z)
        seen[d.id] = true
    end
    local me = if config.MAP_ICONS == "game" then core.who() or "j" else "j"
    for _, o in ipairs(if config.MAP_ICONS == "off" then {} else store.all()) do
        local item = catalog.get(o.item)
        local x, y, z = garage.icon_at(o, ped)
        if item ~= nil and x ~= nil and y ~= nil and z ~= nil then
            local key, look = "aircraft" .. o.n, if item.heli then "heli" else "plane"
            if config.MAP_ICONS == "game" then
                local who = o.who or me -- (bought before the owner was kept: whoever is played now)
                blip(key, who .. look, "Your " .. item.name, x, y, z,
                    { style = OWNED[who], sprite = if item.heli then HELI else PLANE })
            else
                blip(key, look, "Your " .. item.name, x, y, z)
            end
            seen[key] = true
        end
    end
    for key in pairs(table.clone(blips)) do
        if not seen[key] then unblip(key) end
    end
end

-- The airliners' doors are too high to reach from the ground: a button by the nose takes them up into
-- the cockpit, the way the game's own scripts seat somebody. Only while they stand by one of theirs.
local LADDER = 14 -- metres from the nose's shadow
local board: { p: number, n: number }? = nil
local next_board = 0
local function no_ladder()
    if board ~= nil then
        Prompt.remove(board.p)
        board = nil
    end
end

function ladder(ped: string, x: number, y: number, z: number, aboard: boolean)
    local b = board
    if b ~= nil then
        if not Prompt.exists(b.p) then
            board = nil
        elseif Prompt.pressed(b.p) then
            no_ladder()
            next_board = core.now() + 3
            for _, o in ipairs(store.all()) do
                local v = garage.entity(o)
                if o.n == b.n and v ~= nil and core.exists(v) and not core.occupied(v) and not aboard then
                    core.try("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, v, -1)
                    core.log("taken up into the cockpit of " .. o.item)
                end
            end
            return
        end
    end
    if core.now() < next_board then return end
    next_board = core.now() + 0.5
    for _, o in ipairs(store.all()) do
        local item, v = catalog.get(o.item), garage.entity(o)
        if item ~= nil and item.tier == 3 and v ~= nil and not aboard and core.exists(v) and core.speed(v) < 0.5 then
            local vx, vy = core.coords(v)
            if vx ~= nil and vy ~= nil then
                local nx, ny = parking.point(vx, vy, core.heading(v), 0, item.size.front * 0.7)
                if core.flat(x, y, nx, ny) < LADDER and not core.occupied(v) then
                    if board == nil or board.n ~= o.n then
                        no_ladder()
                        local id, why = Prompt.at(nx, ny, z + 0.5, "CLIMB TO THE COCKPIT")
                        if id ~= nil then board = { p = id, n = o.n } else core.log_once("board", "button not made: " .. tostring(why)) end
                    end
                    return
                end
            end
        end
    end
    no_ladder()
end

function M.tick(ped: string)
    local x, y, z = core.coords(ped)
    if x == nil or y == nil or z == nil then return end
    if core.now() >= next_blips then
        next_blips = core.now() + 1
        map_icons(ped)
    end
    check_way(x, y)
    local aboard = core.using(ped) ~= nil
    ladder(ped, x, y, z, aboard)
    for _, d in ipairs(places.HANGARS) do
        local near = not orders.mine(d) and core.flat(x, y, d.x, d.y) < SHOW and math.abs(z - d.z) < 5 and not aboard
        if open_at == d and not near then close() end
        if near and open_at == nil then
            local p = prompts[d.id]
            if p ~= nil and not Prompt.exists(p) then
                drop(d.id)
                p = nil
            end
            if p == nil then
                local id, why = Prompt.at(d.x, d.y, d.z + 1, "BUY THIS HANGAR " .. core.money(d.price))
                if id ~= nil then prompts[d.id] = id else core.log_once("prompt", "button not made: " .. tostring(why)) end
            elseif Prompt.pressed(p) then
                drop(d.id)
                offer(d)
            end
        else
            drop(d.id)
        end
    end
end

-- Another save was loaded.
function M.reset()
    close()
    for id in pairs(table.clone(prompts)) do drop(id) end
    for key in pairs(table.clone(blips)) do unblip(key) end
    no_ladder()
    next_blips = 0
    way = nil
end

return M
