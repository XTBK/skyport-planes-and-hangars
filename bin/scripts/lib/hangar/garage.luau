--!strict
-- Planes & Hangars: the owned aircraft in the world. One is parked at its hangar when the player
-- comes near. Left near one of their hangars it is put back on its place there once they have gone.
-- Left far away it stays where it is, in every session, until they fly it home or pay to have it
-- brought back.

local core = require("hangar/core")
local catalog = require("hangar/catalog")
local places = require("hangar/places")
local store = require("hangar/store")
local parking = require("hangar/parking")
local config = require("hangar/config")

local M = {}

local NEAR = 180 -- metres from its place at which an aircraft is made
local CLOSE = 200 -- metres from a hangar of theirs that still count as left at it
local HIGH = 90 -- metres above a place at which a player flying over does not count as near
local DELIVERY = if config.TEST then config.TEST_DELIVERY else 20 -- seconds from buying to its hangar
local IN_SIGHT = 5 -- seconds more it waits for the player to look away
-- The game's search for vehicles (read in its code, 12-17) gives only the kinds asked for: 4096 helicopters,
-- 8192 boats, 16384 planes; cars and motorbikes only when none of those three is asked (without 16384 it
-- never found a plane: three were made on one place). The low bits let more through: 1 police, 2 a
-- mission's (what the mod makes counts as one), 4 the game's own, 8, 16, 32, 64 ones with people in them
-- or getting in (the player too). A search that leaves one out sees nothing there.
local ALL = 28678 + 8 + 16 + 32 + 64 -- every kind but cars, also with somebody in it
local CARS = 127 -- cars and motorbikes, whoever is in them
local FLAGS = { ALL, CARS } -- the search flags tried to find one (which one works is logged)

-- told: the player knows it is left here; noted: when its place was last written down on the way;
-- back, back_at: how often it was put back on its place in a row, and when;
-- moor: it is to be put on a place at its hangar; checks, at: the looks after it was parked
type Live = { ent: string, lx: number?, ly: number?, lz: number?, item: catalog.Item?, used: boolean?, ridden: boolean, checks: number?, at: number?, moor: boolean?, told: boolean?, noted: number?, back: number?, back_at: number? }
local live: { [number]: Live } = {} -- by Owned.n
local retry_at: { [number]: number } = {}
local tries: { [number]: number } = {}
local fails: { [number]: number } = {} -- made, but no good

M.NEW = 9 -- the heading of one never delivered yet (a real one is within -pi..pi)
M.busy = false -- one is being made
M.epoch = 0 -- goes up when another save is loaded; work begun before then is dropped

-- Those that were taken out of sight and are still in the game. It may clear them away by itself;
-- should it never do so, no more than MOST are ever left: then no new one is made until some are
-- gone or the game was restarted. (The game has room for 700 vehicles.)
local MOST = 24
local hidden: { [string]: boolean } = {}
local lost_track = 0 -- asked for, taken by the game, and never found
local LOST_MOST = 3
local wrecks: { string } = {} -- taken out once nobody looks and nobody is in them
M.made = 0 -- how many the game agreed to make

function M.leftovers(): number
    local n = lost_track + #wrecks
    for _ in pairs(hidden) do n += 1 end
    return n
end

local function full(): boolean
    return lost_track >= LOST_MOST or M.leftovers() >= MOST
end

-- Takes one out of the world. False when somebody is in it.
local function remove(v: string): boolean
    if not core.exists(v) then return true end
    if core.occupied(v) then return false end
    if not hidden[v] then
        -- (the game keeps its own icon on the last one they used: sold or brought back, its icon stayed
        -- on the map, 12-17. So the game forgets it first, as its own scripts do.)
        local ped = core.player()
        if ped ~= nil then
            local ok, last = core.try("PED::_GET_LAST_VEHICLE_PED_WAS_USING", "h->h", ped)
            if ok and last == v then core.try("PED::RESET_PED_LAST_VEHICLE", "h->", ped) end
        end
        -- (that alone left the icon, 12-17 evening: the game also keeps the last one driven, and an icon of
        -- its own on the vehicle. Both go; what each call said is written down once.)
        local ok1, driven = core.try("VEHICLE::GET_LAST_DRIVEN_VEHICLE", "->h")
        local cleared = if ok1 and driven == v then core.try("VEHICLE::CLEAR_LAST_DRIVEN_VEHICLE", "->") else nil
        local ok2, icon = core.try("MAP::GET_BLIP_FROM_ENTITY", "h,i32->i32", v, 0)
        local gone = nil
        if ok2 and type(icon) == "number" and icon ~= 0 then
            local ok3, done = pcall(function() return (require("game_ui") :: any).remove_blip(icon) end)
            gone = ok3 and done == true
        end
        core.log_once("icon off", string.format("put away: the last one driven %s (cleared %s), the game's icon on it %s (taken off %s)", tostring(ok1 and driven == v), tostring(cleared), tostring(icon), tostring(gone)))
        core.vanish(v)
        hidden[v] = true
    end
    return true
end

-- The same for one nobody owns any more: tried again until it works.
local function discard(v: string)
    if not remove(v) then table.insert(wrecks, v) end
end

-- One of the game's own, at a hangar. False when there is no room for another leftover.
function M.clear_stray(v: string): boolean
    return not full() and remove(v)
end

local next_sweep = 0
local function clear_wrecks()
    for i = #wrecks, 1, -1 do
        local v = wrecks[i]
        local x, y = nil, nil
        if core.exists(v) then x, y = core.coords(v) end
        if x == nil or y == nil or (not core.in_view(x, y) and remove(v)) then table.remove(wrecks, i) end
    end
    if core.now() >= next_sweep then
        next_sweep = core.now() + 10
        for v in pairs(table.clone(hidden)) do
            if not core.exists(v) then
                hidden[v] = nil
                core.log_once("cleared", "the game clears away aircraft that were taken out of sight: good")
            end
        end
    end
end

local function is_live(v: string): boolean
    if hidden[v] then return true end
    for _, l in pairs(live) do
        if l.ent == v then return true end
    end
    return false
end

-- Is this one of the aircraft we put in the world?
function M.ours(v: string): boolean
    return is_live(v)
end

-- ---------------------------------------------------------------------------
-- The place
-- ---------------------------------------------------------------------------
local function ground_z(x: number, y: number, z: number): number?
    local out, normal = buffer.create(16), buffer.create(16)
    local ok, hit = core.try("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, z, out, normal)
    if not ok or hit ~= true then return nil end
    return buffer.readf32(out, 0)
end

local function closest(x: number, y: number, z: number, radius: number, model: string, flag: number): string?
    local ok, v = core.try("VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", x, y, z, radius, model, flag)
    return if ok and core.exists(v) then v else nil
end

local function find(item: catalog.Item, x: number, y: number, z: number, radius: number): string?
    for _, f in ipairs(FLAGS) do
        local v = closest(x, y, z, radius, item.key, f)
        if v ~= nil and catalog.same_model(item, core.model_of(v)) then
            core.log_once("flag", "aircraft are found with search flag " .. f)
            return v
        end
    end
    return nil
end

-- Room at a hangar: one that takes it all, or two small ones.
function M.room(d: places.Hangar, item: catalog.Item, but: store.Owned?): boolean
    if item.tier > d.tier then return false end
    local taken = 0
    for _, o in ipairs(store.at(d.id)) do
        local i = catalog.get(o.item)
        if o ~= but then taken += if i ~= nil and i.small then 1 else 2 end
    end
    return taken + (if item.small then 1 else 2) <= 2
end

-- Hangars where no free place was found for one, with the time that was. (Asked again later: what
-- stood in the way may have gone.)
local none: { [string]: number } = {}
local ASK_AGAIN = 120
function M.no_place(d: places.Hangar, item: catalog.Item): boolean
    local t = none[d.id .. item.id]
    return t ~= nil and core.now() - t < ASK_AGAIN
end

-- Places where one did not stand well once it was put there (a tree, a prop the map does not tell of).
local bad: { [string]: boolean } = {}
local function spot_key(item: catalog.Item, x: number, y: number): string
    return string.format("%s %.0f %.0f", if item.small then "s" else item.id, x, y)
end

-- May one of the game's own be taken away? (strays.luau says)
M.may_clear = function(_: string): boolean return false end

-- Another vehicle where this one would stand. (hidden ones do not count)
local ANY = "0x0000000000000000"
local function in_way(item: catalog.Item, x: number, y: number, z: number, h: number, but: string?): string?
    local s = item.size
    local r = math.clamp((s.front + s.back) * 0.18, 2.5, 12)
    local looks = { { 0, (s.front - s.back) / 2 }, { 0, s.front - r * 0.7 }, { 0, r * 0.7 - s.back } }
    if s.w > 9 then
        table.insert(looks, { s.w / 2 - r * 0.7, 0 })
        table.insert(looks, { r * 0.7 - s.w / 2, 0 })
    end
    if s.w > 40 then
        table.insert(looks, { s.w / 4, 0 })
        table.insert(looks, { -s.w / 4, 0 })
    end
    for _, p in ipairs(looks) do
        local px, py = parking.point(x, y, h, p[1], p[2])
        -- (a car too, and a police one: the two searches give different kinds)
        for _, f in ipairs({ ALL + 1, CARS }) do
            local v = closest(px, py, z, r, ANY, f)
            if v ~= nil and v ~= but and not hidden[v] then return v end
        end
    end
    return nil
end

-- Does the player stand where this one is to be? It would be put right on top of them.
function M.under(item: catalog.Item, x: number, y: number, z: number, h: number): boolean
    local ped = core.player()
    if ped == nil then return false end
    local px, py, pz = core.coords(ped)
    if px == nil or py == nil or pz == nil or math.abs(pz - z) > 12 then return false end
    local dx, dy, s = px - x, py - y, item.size
    local right, ahead = dx * math.cos(h) + dy * math.sin(h), dy * math.cos(h) - dx * math.sin(h)
    return math.abs(right) < s.w / 2 + 0.8 and ahead > -s.back - 0.8 and ahead < s.front + 0.8
end

local told_under: { [number]: boolean } = {}
local function step_aside(o: store.Owned, item: catalog.Item, x: number, y: number, z: number, h: number): boolean
    if not M.under(item, x, y, z, h) then return false end
    retry_at[o.n] = core.now() + 1
    if not told_under[o.n] then
        told_under[o.n] = true
        core.notice(item.name, "You stand right where it is to be parked. Step away and it comes.", 8)
    end
    return true
end

-- True once nothing stands there; one of the game's own is taken away when nobody sees it.
local function clear_way(item: catalog.Item, x: number, y: number, z: number, h: number, but: string?): boolean
    for _ = 1, 3 do
        local v = in_way(item, x, y, z, h, but)
        if v == nil then return true end
        if is_live(v) or not M.may_clear(v) or not M.clear_stray(v) then return false end
        core.log("one of the game's own stood on the place of " .. item.name .. ": taken away")
        WAIT(100)
    end
    return in_way(item, x, y, z, h, but) == nil
end

-- The place at the hangar for this one: { x, y, z of its own point, heading }. Second answer: why
-- not, "far" (the game has not loaded the place yet) or "full". (waits)
local function berth(o: store.Owned, item: catalog.Item, d: places.Hangar): ({ number }?, string?)
    local others: { parking.Other } = {}
    for _, p in ipairs(store.at(d.id)) do
        local i = catalog.get(p.item)
        if p ~= o and i ~= nil and not p.lost and not p.wait and not p.out and p.h ~= M.NEW then
            table.insert(others, { x = p.x, y = p.y, h = p.h, size = i.size })
        end
    end
    local l = live[o.n]
    local spot, why = parking.fit(d, item, others, ground_z, function(s: parking.Spot): boolean
        return bad[spot_key(item, s.x, s.y)] == true or not clear_way(item, s.x, s.y, s.z + 1.5, s.h, if l ~= nil then l.ent else nil)
    end, function() WAIT(0) end)
    if spot == nil then return nil, why end
    return { spot.x, spot.y, spot.z + item.size.low, spot.h }, nil
end

-- ---------------------------------------------------------------------------
-- Making one (waits: only from the work handler)
-- ---------------------------------------------------------------------------
-- As the player's own: unlocked, not stolen, no wanted level for taking it.
local function settle(v: string)
    -- (not claimed with SET_ENTITY_AS_MISSION_ENTITY: a claim cannot be given back by a script
    -- that does not own it. Should the game take it away far off, it is made again.)
    core.try("VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, 1)
    core.try("VEHICLE::SET_VEHICLE_IS_STOLEN", "h,b->", v, false)
end

local function turned(v: string, h: number): number
    return math.abs((core.heading(v) - h + math.pi) % (2 * math.pi) - math.pi)
end

-- Put exactly where it belongs, level and on its wheels.
local function park(v: string, x: number, y: number, z: number, h: number)
    local cx, cy, cz = core.coords(v)
    if cx == nil or cy == nil or cz == nil then return end
    if core.flat(cx, cy, x, y) > 0.25 or math.abs(cz - z) > 3 or turned(v, h) > 0.05 or core.upright(v) < 0.95 then
        core.try("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", v, x, y, z + 0.3, false, false, false, 0)
        core.try("ENTITY::SET_ENTITY_ROTATION", "h,v3,i32,b->", v, 0, 0, h, 2, false)
        core.try("ENTITY::SET_ENTITY_HEADING", "h,f32->", v, h)
    end
    if not core.in_water(v) then core.try("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", v, true, 0, false) end
end

-- Fit to be used: not a wreck, the right way up, not in water it does not belong in.
local function sound(item: catalog.Item, v: string): boolean
    return not core.dead(v) and core.upright(v) > 0.7 and (item.floats or not core.in_water(v))
end

local function wait_for(secs: number, epoch: number, f: () -> any): any
    local t0 = core.now()
    while core.now() - t0 < secs and epoch == M.epoch do
        local r = f()
        if r then return r end
        WAIT(50)
    end
    return nil
end

local function load(item: catalog.Item, epoch: number): boolean
    core.try("STREAMING::REQUEST_MODEL", "u64,b->", item.key, false)
    return wait_for(15, epoch, function()
        local ok, l = core.try("STREAMING::HAS_MODEL_LOADED", "u64->b", item.key)
        return ok and l == true
    end) == true
end

-- Asked for and not there in time: where. It may still come, and is theirs then. (What the mod makes
-- counts as a mission's, seen in the game 12-17, so that alone does not say whose it is.)
local missed: { { key: string, x: number, y: number } } = {}
local function can_be_ours(item: catalog.Item, v: string): boolean
    if not M.foreign(v) then return true end
    local x, y = core.coords(v)
    for _, m in ipairs(missed) do
        if x ~= nil and y ~= nil and m.key == item.key and core.flat(x, y, m.x, m.y) < 8 then return true end
    end
    return false
end

local function came(item: catalog.Item, x: number, y: number)
    lost_track = math.max(0, lost_track - 1)
    for i = #missed, 1, -1 do
        if missed[i].key == item.key and core.flat(x, y, missed[i].x, missed[i].y) < 8 then table.remove(missed, i) end
    end
end

-- Stands it there and watches it come to rest. False when it does not stay where it was put.
local function stand(item: catalog.Item, v: string, x: number, y: number, z: number, h: number, epoch: number): boolean
    park(v, x, y, z, h)
    -- (the ground under it may still be on its way: without it, it would fall through)
    wait_for(5, epoch, function()
        local ok, there = core.try("ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", v)
        return not ok or there == true
    end)
    park(v, x, y, z, h)
    local calm = 0
    return wait_for(6, epoch, function(): any
        local cx, cy, cz = core.coords(v)
        if cx == nil or cy == nil or cz == nil then return false end
        local afloat = item.floats and core.in_water(v) -- (the waves move it a little)
        local ok = core.speed(v) < (if afloat then 1.5 else 0.3) and core.flat(cx, cy, x, y) < (if afloat then 5 else 1.5) and math.abs(cz - z) < 4 and sound(item, v)
        calm = if ok then calm + 1 else 0
        return calm >= 6
    end) == true
end

-- Makes the aircraft (x, y, z is its own point) and returns it once it stands; nil and why when it
-- did not work out, with nothing left behind.
function M.make(item: catalog.Item, x: number, y: number, z: number, h: number): (string?, string?)
    local epoch = M.epoch
    local function done(v: string?, why: string?): (string?, string?)
        core.try("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", item.key)
        if v == nil then core.log(item.name .. " not made: " .. tostring(why)) end
        return v, why
    end
    -- one that was asked for before and came late, or was there before the mod was loaded again
    local there, tx, ty = find(item, x, y, z, 6), x, y
    if there == nil or is_live(there) then
        for _, m in ipairs(missed) do
            local late = if m.key == item.key then find(item, m.x, m.y, z, 8) else nil
            if late ~= nil and not is_live(late) then there, tx, ty = late, m.x, m.y end
        end
    end
    if there ~= nil and not is_live(there) and can_be_ours(item, there) and not core.occupied(there) and sound(item, there) then
        came(item, tx, ty)
        settle(there)
        park(there, x, y, z, h)
        core.log(item.name .. " was there already: taken")
        return there
    end
    -- one was made and cannot be seen: never another on top of it
    for _, m in ipairs(missed) do
        if m.key == item.key and core.flat(x, y, m.x, m.y) < 300 then
            core.log_once("unseen " .. item.id, item.name .. " was made and cannot be seen: no other is made until the game was started again")
            core.notice_once("unseen " .. item.id, item.name, "It did not turn up. Save your game and start it again.")
            return nil, "unseen"
        end
    end
    if full() then
        core.log_once("full", string.format("%d aircraft are left over: none is made until some are gone", M.leftovers()))
        return nil, "full"
    end
    if not load(item, epoch) then return done(nil, "the model did not load") end
    if not clear_way(item, x, y, z, h) then return done(nil, "something is in the way") end

    local answer = wait_for(5, epoch, function()
        if epoch ~= M.epoch then return -1 end
        local ok, r = core.try("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", item.key, x, y, z + 0.4, h)
        if not ok then return -1 end
        return if r == 0 then nil else r
    end)
    if answer ~= 1 then return done(nil, "the game refused it (" .. tostring(answer) .. ")") end
    M.made += 1
    lost_track += 1
    local v = wait_for(6, epoch, function()
        local f = find(item, x, y, z, 8)
        return if f ~= nil and not is_live(f) then f else nil
    end)
    if v == nil then
        if epoch ~= M.epoch then
            lost_track = math.max(0, lost_track - 1) -- (another save was loaded: it went with the old world)
        else
            table.insert(missed, { key = item.key, x = x, y = y })
        end
        return done(nil, "it was asked for but not found")
    end
    lost_track = math.max(0, lost_track - 1)
    settle(v)
    core.try("ENTITY::SET_ENTITY_VISIBLE", "h,b->", v, false) -- seen only once it stands (M.adopt)
    if not stand(item, v, x, y, z, h, epoch) then
        local cx, cy, cz = core.coords(v)
        core.log(string.format("%s did not stand at %.1f %.1f %.1f: it was at %.1f %.1f %.1f, upright %.2f", item.name, x, y, z,
            cx or 0, cy or 0, cz or 0, core.upright(v)))
        discard(v)
        return done(nil, "it did not stand there")
    end
    return done(v, nil)
end

-- Is it one a mission holds? Never taken as ours.
function M.foreign(v: string): boolean
    local ok, m = core.try("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", v)
    return ok and m == true
end

-- One is painted before it is seen (paint.luau sets this).
M.dress = function(_: store.Owned, _: catalog.Item, _: string) end
M.veiled = function(_: store.Owned): boolean return false end -- (the paint says: not shown before it is painted)

local function dressed(o: store.Owned, item: catalog.Item, v: string)
    local ok, err = pcall(M.dress, o, item, v)
    if not ok then core.log_once("dress " .. tostring(err), "not painted: " .. tostring(err)) end
end

-- The aircraft itself while it is out.
function M.entity(o: store.Owned): string?
    local l = live[o.n]
    return if l ~= nil then l.ent else nil
end

-- Hands one that was just made to an owner's entry.
function M.adopt(o: store.Owned, v: string)
    local known = live[o.n] ~= nil and live[o.n].ent == v -- (only moved: it is dressed)
    live[o.n] = { ent = v, ridden = o.out, told = o.out, checks = 0, at = core.now() + 2 }
    local item = catalog.get(o.item)
    told_under[o.n] = nil
    if not known and item ~= nil then dressed(o, item, v) end
    if known or not M.veiled(o) then core.try("ENTITY::SET_ENTITY_VISIBLE", "h,b->", v, true) end
end

-- ---------------------------------------------------------------------------
-- Every quarter second
-- ---------------------------------------------------------------------------
function M.is_out(o: store.Owned): boolean
    return live[o.n] ~= nil
end

function M.ridden_now(o: store.Owned, ped: string): boolean
    local l = live[o.n]
    return l ~= nil and core.using(ped) == l.ent
end

-- The game remembers the last aircraft they used: it unloads it when they go away and puts it back
-- when they return (seen in the game, 12-17: it stood inside the one made here). That one is
-- taken as theirs, so there is never a second.
local was: { [string]: number } = {} -- theirs that the game unloaded, and whose it was
-- Where the game unloaded one of theirs: should it put it back there while theirs is somewhere else
-- by now (brought to them, moved, sold), that one is taken away.
type Ghost = { n: number, item: catalog.Item, x: number, y: number, z: number }
local ghosts: { Ghost } = {}
local function left_behind(n: number, item: catalog.Item, x: number, y: number, z: number)
    for _, g in ipairs(ghosts) do
        if g.item == item and core.flat(g.x, g.y, x, y) < 6 then
            g.n = n
            return
        end
    end
    if #ghosts >= 24 then table.remove(ghosts, 1) end
    table.insert(ghosts, { n = n, item = item, x = x, y = y, z = z })
end

local function note_place(n: number, l: Live)
    if l.item ~= nil and l.lx ~= nil and l.ly ~= nil and l.lz ~= nil then left_behind(n, l.item, l.lx, l.ly, l.lz) end
end

-- The mod is about to move theirs while it is still loaded: the game may remember the old place.
local function note_move(n: number, item: catalog.Item, v: string)
    local x, y, z = core.coords(v)
    if x ~= nil and y ~= nil and z ~= nil then left_behind(n, item, x, y, z) end
end

-- What they used that is not theirs (taken from somebody): never cleared away as an extra.
local borrowed: { [string]: boolean } = {}

local function remembered(ped: string): { string }
    local out: { string } = {}
    local ok, a = core.try("PED::_GET_LAST_VEHICLE_PED_WAS_USING", "h->h", ped)
    if ok and type(a) == "string" and core.exists(a) then table.insert(out, a) end
    local ok2, b = core.try("VEHICLE::GET_LAST_DRIVEN_VEHICLE", "->h")
    if ok2 and type(b) == "string" and b ~= a and core.exists(b) then table.insert(out, b) end
    return out
end

-- Is v the one of entry o, put back by the game? x, y: where theirs is, or is to be.
local function put_back(v: string, o: store.Owned, item: catalog.Item, x: number, y: number): boolean
    if is_live(v) or core.dead(v) or not catalog.same_model(item, core.model_of(v)) then return false end
    if was[v] ~= nil then return was[v] == o.n end
    local vx, vy = core.coords(v)
    return vx ~= nil and vy ~= nil and core.flat(vx, vy, x, y) < 6
end

-- The hangar of theirs one standing at x, y belongs to now: its own first, then the nearest with
-- room for it. nil when it is far from them all.
local function home_for(o: store.Owned, item: catalog.Item, x: number, y: number): places.Hangar?
    local best, near = nil :: places.Hangar?, CLOSE
    for _, d in ipairs(places.HANGARS) do
        local m = core.flat(x, y, d.x, d.y)
        if d.id == o.hangar and m < CLOSE then return d end
        if m < near and store.has_hangar(d.id) and M.room(d, item, o) then best, near = d, m end
    end
    return best
end

local function wrecked(o: store.Owned, item: catalog.Item, l: Live)
    o.lost, o.out, o.wait = true, false, false
    live[o.n] = nil
    table.insert(wrecks, l.ent)
    store.write()
    core.log(item.name .. " wrecked")
    core.notice(item.name .. " wrecked", "Have it repaired for " .. core.money(catalog.recover(item)) .. " in the SKYPORT app.")
end

-- How far they have to be from it to have left it.
local function leave(item: catalog.Item): number
    return 50 + (item.size.front + item.size.back) / 2
end

local function watch(o: store.Owned, item: catalog.Item, d: places.Hangar, l: Live, ped: string, px: number, py: number)
    if not core.exists(l.ent) then
        -- taken away by the game: made again where it belongs when they come near
        was[l.ent] = o.n
        note_place(o.n, l)
        live[o.n] = nil
        return
    end
    if core.dead(l.ent) then
        wrecked(o, item, l)
        return
    end
    if core.using(ped) == l.ent then
        l.used = true
        l.ridden, l.moor, l.checks, l.told = true, false, nil, nil
        -- A save made on the way: on the ground far from its hangar it is there the next time, in the
        -- air or near its hangar it is back home. (Never in the air: it would come down on its own.)
        if core.now() >= (l.noted or 0) then
            l.noted = core.now() + 5
            local rx, ry, rz = core.coords(l.ent)
            if rx ~= nil and ry ~= nil and rz ~= nil then
                local down = core.speed(l.ent) < 1 and not core.in_air(l.ent) and sound(item, l.ent)
                if down and core.flat(rx, ry, d.x, d.y) > CLOSE then
                    if not o.out or core.flat(rx, ry, o.x, o.y) > 3 then
                        o.out, o.wait = true, false
                        o.x, o.y, o.z, o.h = rx, ry, rz, core.heading(l.ent)
                        store.write()
                    end
                elseif o.out then
                    M.fresh(o)
                    o.out, o.wait = false, true
                    store.write()
                end
            end
        end
        return
    end
    local x, y, z = core.coords(l.ent)
    if x == nil or y == nil or z == nil then return end
    l.lx, l.ly, l.lz, l.item = x, y, z, item
    if l.used and core.using(ped) == nil and core.flat(px, py, x, y) > 6 then
        -- The game is to forget it as the last one they used, as its own scripts do with the cars
        -- they own: else it puts its own icon over ours, and the vehicle back where it once was.
        l.used = nil
        local ok, last = core.try("PED::_GET_LAST_VEHICLE_PED_WAS_USING", "h->h", ped)
        if ok and last == l.ent then
            local done = core.try("PED::RESET_PED_LAST_VEHICLE", "h->", ped)
            core.log_once("forget", "the game forgets it as the last one used: " .. tostring(done))
        end
    end
    if l.ridden then
        if core.speed(l.ent) >= 1 or core.in_air(l.ent) then return end -- still rolling, or coming down without them
        local far = core.flat(px, py, x, y)
        if core.in_water(l.ent) and not item.floats then
            if far > 10 then wrecked(o, item, l) end -- ditched in the water
            return
        end
        local at = home_for(o, item, x, y)
        if at == nil then
            -- far from them all: it stays where it is, until it is flown home or brought back
            if not o.out or core.flat(x, y, o.x, o.y) > 3 then
                o.out, o.wait = true, false
                o.x, o.y, o.z, o.h = x, y, z, core.heading(l.ent)
                store.write()
            end
            if not l.told then
                l.told = true
                core.log(string.format("%s left out at %.1f %.1f %.1f", item.name, x, y, z))
                core.notice(item.name .. " left here", "Far from your hangars. It stays here until you fly it home, or pay to have it brought back.", 8)
            end
            return
        end
        if far <= leave(item) then
            if not l.told then
                l.told = true
                core.notice(item.name, "It goes back to its place at " .. at.name .. " when you leave.")
            end
            return
        end
        -- they have gone: back on its own place, or a new one is looked for (M.work)
        local same = at.id == o.hangar and not o.out and not o.wait and o.h ~= M.NEW
        if not same then
            M.fresh(o)
            o.hangar, o.wait = at.id, true
            o.x, o.y, o.z, o.h = x, y, z, core.heading(l.ent)
        end
        o.out = false
        l.ridden, l.checks, l.told, l.moor = false, nil, nil, not same
        store.write()
        core.log(string.format("%s left at %s", item.name, at.id))
    elseif not o.wait and not l.moor and l.checks == nil
        and (core.flat(x, y, o.x, o.y) > 1.5 or z < o.z - 3 or turned(l.ent, o.h) > 0.35 or core.upright(l.ent) < 0.9) then
        -- not on its place: put there while nobody looks and nobody is in it
        if core.now() < (retry_at[o.n] or 0) or core.in_view(x, y) or core.in_view(o.x, o.y) or core.occupied(l.ent)
            or M.under(item, o.x, o.y, o.z, o.h) then return end
        retry_at[o.n] = core.now() + 5
        l.back = if core.now() - (l.back_at or 0) < 60 then (l.back or 0) + 1 else 1
        l.back_at = core.now()
        if l.back > 3 then bad[spot_key(item, o.x, o.y)] = true end -- (it does not stay there: never put there for ever)
        if l.back > 3 or in_way(item, o.x, o.y, o.z, o.h, l.ent) ~= nil then
            l.back = nil
            M.fresh(o)
            o.wait, l.moor = true, true -- (taken: another place is looked for)
            store.write()
            return
        end
        core.try("VEHICLE::SET_VEHICLE_FIXED", "h->", l.ent) -- looked after by the hangar
        pcall(M.dress, o, item, l.ent) -- (and its paint, should the repair have taken it off)
        if core.flat(x, y, o.x, o.y) > 6 then note_move(o.n, item, l.ent) end
        park(l.ent, o.x, o.y, o.z, o.h)
        core.log_once("back " .. o.n .. " " .. math.floor(core.now() / 600), item.name .. " put back on its place")
    elseif l.checks ~= nil and core.now() >= (l.at or 0) then
        -- still where it was parked? (a few looks after it was put there)
        local off = core.flat(x, y, o.x, o.y)
        l.checks, l.at = l.checks + 1, core.now() + 4
        if l.checks == 1 then
            core.log(string.format("%s stands %.2f m from its place, %.2f m from its height, upright %.2f", item.name, off, z - o.z, core.upright(l.ent)))
        end
        if off > 0.8 and not core.occupied(l.ent) then park(l.ent, o.x, o.y, o.z, o.h) end
        if l.checks >= 3 then l.checks = nil end
    end
end

-- The places where theirs stand: the game is to put none of its own there.
export type Rest = { n: number, x: number, y: number, z: number, h: number, w: number, l: number, ent: string? }
function M.resting(): { Rest }
    local out: { Rest } = {}
    for _, o in ipairs(store.all()) do
        local item, l = catalog.get(o.item), live[o.n]
        if item ~= nil and not o.lost and not o.wait and o.h ~= M.NEW then
            local s = item.size
            local x, y = parking.point(o.x, o.y, o.h, 0, (s.front - s.back) / 2)
            table.insert(out, { n = o.n, x = x, y = y, z = o.z, h = o.h, w = s.w, l = s.front + s.back, ent = if l ~= nil then l.ent else nil })
        end
    end
    return out
end

-- Where it is now if it was left somewhere away from its hangar, for its waypoint.
function M.left_at(o: store.Owned, ped: string): (number?, number?, number?)
    local l, d = live[o.n], places.get(o.hangar)
    if l == nil and o.out and not o.lost then return o.x, o.y, o.z end
    if l == nil or d == nil or not core.exists(l.ent) or core.using(ped) == l.ent then return nil, nil, nil end
    local x, y, z = core.coords(l.ent)
    if x == nil or y == nil or z == nil or core.flat(x, y, d.x, d.y) < CLOSE then return nil, nil, nil end
    return x, y, z
end

-- Where its map icon goes, parked or left out. nil: none now (a wreck, or they are in it).
function M.icon_at(o: store.Owned, ped: string): (number?, number?, number?)
    if o.lost or M.ridden_now(o, ped) then return nil, nil, nil end
    local l = live[o.n]
    if l ~= nil and core.exists(l.ent) then
        local x, y, z = core.coords(l.ent)
        if x ~= nil then return x, y, z end
    end
    local d = places.get(o.hangar)
    if o.wait and d ~= nil then return d.x, d.y, d.z end -- (its place is not known yet)
    return o.x, o.y, o.z
end

-- Was one asked for at that place, and may it still come? (set further down)
local awaited = function(_: number, _: number): boolean return false end
local function lay_ghosts(ped: string)
    if #ghosts == 0 then return end
    local px, py = core.coords(ped)
    if px == nil or py == nil then return end
    for i = #ghosts, 1, -1 do
        local g = ghosts[i]
        local far = core.flat(px, py, g.x, g.y)
        if far < 160 then
            local o: store.Owned? = nil
            for _, p in ipairs(store.all()) do
                if p.n == g.n then o = p end
            end
            local l = live[g.n]
            -- theirs belongs on that very spot: M.work takes the game's one as theirs
            local here = false
            for _, p in ipairs(store.all()) do
                if p.item == g.item.id and not p.wait and not p.lost and core.flat(p.x, p.y, g.x, g.y) < 6 then
                    here = true
                    l = live[p.n]
                end
            end
            if not here and not awaited(g.x, g.y) then
                local v = find(g.item, g.x, g.y, g.z, 8)
                if v ~= nil and not is_live(v) and not core.dead(v) then
                    if core.using(ped) == v then
                        -- they took that one: it is theirs now, and the other one goes
                        if o ~= nil and o.item == g.item.id and (l == nil or remove(l.ent)) then
                            live[g.n] = { ent = v, ridden = true }
                            dressed(o, g.item, v)
                            o.wait = false
                            core.log(g.item.name .. ": they took the one the game had put back: the other one taken away")
                        end
                        table.remove(ghosts, i)
                    elseif not borrowed[v] and not core.occupied(v) and (far > 12 or not core.in_view(g.x, g.y)) then
                        discard(v)
                        core.log(g.item.name .. ": the game had put it back where it was before: taken away")
                    end
                end
            elseif l ~= nil and core.exists(l.ent) and far < 40 then
                table.remove(ghosts, i) -- theirs is there, and nothing else came
            end
        end
    end
end

local next_twin = 0
local function twins(ped: string)
    local on = core.using(ped)
    if on ~= nil and not is_live(on) and not borrowed[on] then
        -- (one of theirs that the game put back at a place it knows is not borrowed: lay_ghosts sees to it)
        local x, y = core.coords(on)
        local known = false
        for _, g in ipairs(ghosts) do
            if x ~= nil and y ~= nil and core.flat(x, y, g.x, g.y) < 8 then known = true end
        end
        if not known then borrowed[on] = true end
    end
    if core.now() < next_twin or M.busy or (next(live) == nil and next(was) == nil and #ghosts == 0) then return end
    next_twin = core.now() + 1
    for v in pairs(table.clone(borrowed)) do
        if not core.exists(v) then borrowed[v] = nil end
    end
    lay_ghosts(ped)
    for _, v in ipairs(remembered(ped)) do
        for _, o in ipairs(store.all()) do
            local item, l = catalog.get(o.item), live[o.n]
            if item ~= nil and l == nil and was[v] == o.n and not o.lost and not o.wait and put_back(v, o, item, o.x, o.y) then
                -- the very one, back before another was made: as if they had just got off it
                live[o.n] = { ent = v, ridden = true }
                dressed(o, item, v)
                was[v] = nil
                core.log(item.name .. ": put back by the game: taken as theirs")
                break
            end
            if item ~= nil and l ~= nil and core.exists(l.ent) then
                local x, y = core.coords(l.ent)
                if x ~= nil and y ~= nil and put_back(v, o, item, x, y) then
                    if remove(l.ent) then
                        local aboard = core.using(ped) == v or core.occupied(v)
                        if aboard then
                            live[o.n] = { ent = v, ridden = true }
                            dressed(o, item, v)
                        else
                            M.adopt(o, v)
                        end
                        was[v] = nil
                        core.log(item.name .. ": the game had put it back too: one of the two taken away")
                    elseif not core.occupied(v) then
                        discard(v) -- (they are on the other one)
                        core.log(item.name .. ": the game had put it back too: the empty one taken away")
                    end
                    break
                end
            end
        end
    end
end

function M.tick(ped: string)
    twins(ped)
    clear_wrecks()
    if next(live) == nil then return end
    local px, py = core.coords(ped)
    if px == nil or py == nil then return end
    for _, o in ipairs(store.all()) do
        local l = live[o.n]
        if l ~= nil then
            local item, d = catalog.get(o.item), places.get(o.hangar)
            if item ~= nil and d ~= nil then watch(o, item, d, l, ped, px, py) end
        end
    end
end

-- One on order: a place is found for it at its hangar first.
local told_full: { [number]: boolean } = {}
local asked: { [number]: { number } } = {} -- where one was asked for, should it come late
awaited = function(x: number, y: number): boolean
    for _, a in pairs(asked) do
        if core.flat(a[1], a[2], x, y) < 12 then return true end
    end
    return false
end
local due: { [number]: number } = {} -- when one just bought may come
local spots: { [number]: { any } } = {} -- the place found for one that waits to come

-- It stands there now: its place goes into the save.
local function written(o: store.Owned, v: string, x: number, y: number, z: number, h: number)
    local _, _, cz = core.coords(v)
    o.x, o.y, o.z, o.h, o.wait = x, y, if cz ~= nil and math.abs(cz - z) < 4 then cz else z, h, false
    spots[o.n] = nil
    store.write()
end

local function deliver(o: store.Owned, item: catalog.Item, d: places.Hangar): (string?, boolean?)
    local epoch = M.epoch
    local a = asked[o.n]
    if a ~= nil and live[o.n] == nil then
        local late = find(item, a[1], a[2], a[3], 6)
        if late ~= nil and not is_live(late) and can_be_ours(item, late) and not core.occupied(late) and sound(item, late) then
            came(item, a[1], a[2])
            settle(late)
            park(late, a[1], a[2], a[3], a[4])
            written(o, late, a[1], a[2], a[3], a[4])
            core.log(item.name .. " came late: taken")
            return late
        end
    end
    local b, why = nil :: { number }?, nil :: string?
    local known = spots[o.n]
    if known ~= nil and known[1] == d.id then b = known[2] else
        b, why = berth(o, item, d)
        -- (sold, moved or another save loaded while a place was looked for: nothing is made)
        if epoch ~= M.epoch or o.hangar ~= d.id or not o.wait or table.find(store.all(), o) == nil then return nil, true end
        if b ~= nil then spots[o.n] = { d.id, b } end
    end
    if b == nil then
        if why == "full" then
            none[d.id .. item.id] = core.now()
            core.log_once("place " .. d.id .. item.id, "no free place at " .. d.name .. " for " .. item.name)
            if not told_full[o.n] then
                told_full[o.n] = true
                core.notice(item.name, "There is no free place at " .. d.name .. " right now. It is tried again, or move it to another hangar in the SKYPORT app.", 10)
            end
        else
            core.log_once("far " .. d.id, d.name .. " is not loaded yet: tried again")
            retry_at[o.n] = core.now() + 3
            return nil, true
        end
        return nil
    end
    local x, y, z, h = b[1], b[2], b[3], b[4]
    local l = live[o.n]
    if l ~= nil then
        -- the aircraft itself is there: moved to its place while nobody looks
        local cx, cy = core.coords(l.ent)
        if core.in_view(x, y) or cx == nil or cy == nil or core.in_view(cx, cy) or core.occupied(l.ent)
            or M.under(item, x, y, z, h) then
            retry_at[o.n] = core.now() + 1
            return nil, true
        end
        if not clear_way(item, x, y, z, h, l.ent) then
            spots[o.n] = nil
            retry_at[o.n] = core.now() + 5
            return nil, true
        end
        core.try("VEHICLE::SET_VEHICLE_FIXED", "h->", l.ent) -- looked after by the hangar
        pcall(M.dress, o, item, l.ent) -- (and its paint, should the repair have taken it off)
        note_move(o.n, item, l.ent)
        park(l.ent, x, y, z, h)
        written(o, l.ent, x, y, z, h)
        core.log(string.format("%s moved to its place at %s", item.name, d.id))
        return l.ent
    end
    -- not in front of their eyes, unless they stand there and wait for it
    if core.in_view(x, y) and core.now() < (due[o.n] or 0) + IN_SIGHT then
        retry_at[o.n] = core.now() + 1
        return nil, true
    end
    if step_aside(o, item, x, y, z, h) then return nil, true end
    asked[o.n] = { x, y, z, h }
    local v, no = M.make(item, x, y, z, h)
    if v == nil and (no == "it did not stand there" or no == "something is in the way") then
        if no == "it did not stand there" then bad[spot_key(item, x, y)] = true end
        spots[o.n] = nil -- another place the next time
    end
    if v == nil or epoch ~= M.epoch or table.find(store.all(), o) == nil or o.hangar ~= d.id then return v end
    local new = o.h == M.NEW
    written(o, v, x, y, z, h)
    core.log(string.format("%s parked at %s: %.2f %.2f %.2f facing %.3f", item.name, d.id, x, y, o.z, h))
    if new then core.notice(item.name .. " delivered", "It is parked at " .. d.name .. ". Save your game to keep it.", 8) end
    return v
end

-- Brings out the owned aircraft near the player, one at a time (waits).
function M.work()
    if M.busy or #store.all() == 0 then return end
    local ped = core.player()
    if ped == nil then return end
    local px, py, pz = core.coords(ped)
    if px == nil or py == nil or pz == nil then return end
    for _, o in ipairs(store.all()) do
        local item, d = catalog.get(o.item), places.get(o.hangar)
        local l = live[o.n]
        local x, y, z = o.x, o.y, o.z
        if d ~= nil and not o.out and (o.wait or l ~= nil) then x, y, z = d.x, d.y, d.z end
        if item ~= nil and d ~= nil and not o.lost and (l == nil or l.moor == true)
            and core.flat(px, py, x, y) < NEAR and math.abs(pz - z) < HIGH
            and not (o.wait and M.no_place(d, item))
            and core.now() >= math.max(retry_at[o.n] or 0, due[o.n] or 0) then
            M.busy = true
            local epoch, hangar, made = M.epoch, o.hangar, M.made
            local ok, v, later, why
            if o.wait or l ~= nil then
                ok, v, later = pcall(deliver, o, item, d)
            else
                -- still there from before the mod was loaded again: taken back, not made twice
                local there, theirs = find(item, o.x, o.y, o.z, 4), false
                for _, v in ipairs(remembered(ped)) do -- (put back by the game, also a little way off)
                    if put_back(v, o, item, o.x, o.y) then there, theirs = v, true end
                end
                if there ~= nil and not is_live(there) and (theirs or can_be_ours(item, there)) and not core.occupied(there) and sound(item, there) then
                    settle(there)
                    ok, v = true, there
                    for _, m in ipairs(table.clone(missed)) do
                        if m.key == item.key and core.flat(o.x, o.y, m.x, m.y) < 8 then came(item, m.x, m.y) break end
                    end
                    core.log(item.name .. " was still on its place: taken back")
                elseif step_aside(o, item, o.x, o.y, o.z, o.h) then -- (a save made in the cockpit)
                    ok, later = true, true
                else
                    ok, v, why = pcall(M.make, item, o.x, o.y, o.z, o.h)
                end
            end
            M.busy = false
            if not ok then core.log_once("make" .. tostring(v), "error: " .. tostring(v)) end
            if ok and v ~= nil then
                -- sold, moved or another save loaded while it was made: not theirs any more
                if epoch == M.epoch and o.hangar == hangar and not o.wait and table.find(store.all(), o) ~= nil then
                    tries[o.n] = nil
                    M.adopt(o, v)
                    asked[o.n] = nil
                elseif live[o.n] == nil or live[o.n].ent ~= v then
                    discard(v)
                end
            elseif epoch == M.epoch and later ~= true then
                -- longer between tries each time, so a blocked place never floods the game
                local t = (tries[o.n] or 0) + 1
                tries[o.n] = t
                retry_at[o.n] = core.now() + math.min(5 * 2 ^ (t - 1), 300)
                if M.made > made then
                    -- one was made and was no good: three of those and it is left alone
                    fails[o.n] = (fails[o.n] or 0) + 1
                    if fails[o.n] >= 3 then
                        retry_at[o.n] = math.huge
                        core.log(item.name .. " given up at " .. d.id)
                        core.notice(item.name, "It cannot be parked at " .. d.name .. ". Move it to another hangar or sell it in the SKYPORT app.", 10)
                    end
                elseif v == nil and full() then
                    core.notice_once("full", "The hangars are busy", "Your aircraft comes after the game was started again.")
                end
                -- the place may be blocked for good: another one at the same hangar
                -- (one left out waits there: it is given up only where it was no good, or something stands there for long)
                if t >= 2 and not o.wait and (not o.out or M.made > made or (t >= 5 and why == "something is in the way")) then
                    if o.out then -- back to its hangar, for nothing
                        M.fresh(o)
                        o.out = false
                        core.log(item.name .. ": cannot stand where it was left, back to " .. d.id)
                        core.notice(item.name, "It could not stay where you left it. It is back at " .. d.name .. ".", 8)
                    end
                    o.wait = true
                    store.write()
                end
            end
            return
        end
    end
end

-- Moved to another hangar: the waits of the old place do not count there.
function M.fresh(o: store.Owned)
    retry_at[o.n], tries[o.n], told_full[o.n], asked[o.n], spots[o.n], fails[o.n], due[o.n] = nil, nil, nil, nil, nil, nil, nil
end

-- Just bought: it takes a while to get there.
function M.ordered(o: store.Owned)
    M.fresh(o)
    due[o.n] = core.now() + DELIVERY
end

-- Is somebody in it?
function M.in_use(o: store.Owned, ped: string): boolean
    local l = live[o.n]
    return l ~= nil and core.exists(l.ent) and (core.using(ped) == l.ent or core.occupied(l.ent))
end

-- Takes one out of the world (sold). False while the player is in it.
function M.put_away(o: store.Owned, ped: string): boolean
    local l = live[o.n]
    if l ~= nil and (core.using(ped) == l.ent or not remove(l.ent)) then return false end
    if l ~= nil then note_place(o.n, l) end
    live[o.n] = nil
    M.fresh(o)
    return true
end

-- As after the game was started again (for the tests).
function M.forget_places()
    table.clear(ghosts)
    table.clear(borrowed)
end

-- Another save was loaded, or the mod is leaving.
function M.forget()
    -- (the places are kept: the game may put one back there in the other save too)
    table.clear(was)
    table.clear(missed)
    table.clear(told_under)
    for n, l in pairs(live) do note_place(n, l) end
    M.epoch += 1
    local old = wrecks
    wrecks = {}
    for _, v in ipairs(old) do discard(v) end
    for _, l in pairs(live) do discard(l.ent) end
    live, retry_at, tries, fails, told_full, asked, due, spots, none, bad = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
end

-- The scripts are loaded again while the game runs: the aircraft that are out go to the new
-- version as they are, so none is taken away, doubled or taken from under the player.
function M.hand_over(): { any }
    local out = {}
    for n, l in pairs(live) do table.insert(out, { n, l.ent, l.ridden, l.moor }) end
    for v in pairs(hidden) do table.insert(out, { "hidden", v }) end
    for _, v in ipairs(wrecks) do table.insert(out, { "wreck", v }) end
    for _ = 1, lost_track do table.insert(out, { "lost" }) end
    -- (and where: never another made there by the new version)
    for _, m in ipairs(missed) do table.insert(out, { "missed", m.key, m.x, m.y }) end
    return out
end

function M.take_over(list: any)
    if type(list) ~= "table" then return end
    local taken: { [string]: boolean } = {}
    for _, h in ipairs(list) do
        if h[1] == "lost" then
            lost_track += 1
        elseif h[1] == "missed" and type(h[2]) == "string" and type(h[3]) == "number" and type(h[4]) == "number" then
            table.insert(missed, { key = h[2], x = h[3], y = h[4] })
        elseif h[1] == "wreck" and core.exists(h[2]) then
            table.insert(wrecks, h[2])
        elseif type(h[1]) == "string" and core.exists(h[2]) then
            hidden[h[2]] = true
        end
    end
    for _, o in ipairs(store.all()) do
        for _, h in ipairs(list) do
            local item = catalog.get(o.item)
            if h[1] == o.n and item ~= nil and not o.lost and core.exists(h[2])
                and catalog.same_model(item, core.model_of(h[2])) then
                live[o.n] = { ent = h[2], ridden = h[3] == true, moor = h[4] == true }
                taken[h[2]] = true
                core.log(item.name .. " handed over")
                if M.dress ~= nil then M.dress(o, item, h[2]) end -- (it may have been half done)
            end
        end
    end
    -- one that belongs to nobody in this save is not left standing about
    for _, h in ipairs(list) do
        if type(h[1]) == "number" and not taken[h[2]] and core.exists(h[2]) then table.insert(wrecks, h[2]) end
    end
end

return M
