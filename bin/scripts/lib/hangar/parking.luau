--!strict
-- Planes & Hangars: where an aircraft stands at a hangar. Each hangar has stands that were worked out
-- from the game's map. Before one is used the ground there is read from the game: it must be flat,
-- with nothing built on it and no other aircraft in the way. If a stand is taken, places near it
-- are looked at the same way, the nearest first.
-- Headings are radians, as the game's: the nose points to (-sin h, cos h).

local catalog = require("hangar/catalog")
local places = require("hangar/places")

export type Spot = { x: number, y: number, z: number, h: number } -- the aircraft's own point; z is the ground
export type Other = { x: number, y: number, h: number, size: catalog.Size }
-- The ground at x, y looked for from height z down; nil where there is none.
export type Ground = (x: number, y: number, z: number) -> number?

local M = {}

M.GAP = 2 -- metres kept free round each aircraft
local ROUND = { 6, 12, 18, 24, 30 } -- metres from a stand that are tried

-- A point of the aircraft (metres to its right and ahead) on the map.
function M.point(x: number, y: number, h: number, right: number, ahead: number): (number, number)
    return x + math.cos(h) * right - math.sin(h) * ahead, y + math.sin(h) * right + math.cos(h) * ahead
end

-- Do two of them touch, with `gap` metres between? (two turned boxes)
function M.touch(a: Other, b: Other, gap: number): boolean
    local function box(o: Other): (number, number, number, number)
        local cx, cy = M.point(o.x, o.y, o.h, 0, (o.size.front - o.size.back) / 2)
        return cx, cy, o.size.w / 2, (o.size.front + o.size.back) / 2
    end
    local ax, ay, aw, al = box(a)
    local bx, by, bw, bl = box(b)
    local dx, dy = bx - ax, by - ay
    for _, h in ipairs({ a.h, a.h + math.pi / 2, b.h, b.h + math.pi / 2 }) do
        local ux, uy = math.cos(h), math.sin(h)
        local function half(o: Other, w: number, l: number): number
            return math.abs(math.cos(o.h) * ux + math.sin(o.h) * uy) * w + math.abs(-math.sin(o.h) * ux + math.cos(o.h) * uy) * l
        end
        if math.abs(dx * ux + dy * uy) > half(a, aw, al) + half(b, bw, bl) + gap then return false end
    end
    return true
end

-- The points under an aircraft that are read: along its body, and out to the wing tips.
local function points(s: catalog.Size): { { number } }
    local out = {}
    for _, k in ipairs({ -0.95, -0.6, -0.3, 0, 0.3, 0.6, 0.95 }) do
        table.insert(out, { 0, if k < 0 then -k * -s.back else k * s.front })
    end
    for _, k in ipairs({ -0.95, -0.55, -0.25, 0.25, 0.55, 0.95 }) do
        table.insert(out, { k * s.w / 2, 0 })
    end
    return out
end

-- The ground's height for it there. nil and why: "far" (the game has not loaded the place),
-- "uneven", or "built" (something stands there or hangs over it).
function M.level(ground: Ground, x: number, y: number, h: number, size: catalog.Size, near_z: number): (number?, string?)
    local z0 = ground(x, y, near_z + 3)
    if z0 == nil then return nil, "far" end
    if math.abs(z0 - near_z) > 4 then return nil, "uneven" end
    -- the body and the wheels want flatter ground than the wing tips, which are in the air
    local body, tips = math.clamp(size.front * 0.05, 0.35, 0.9), 1.1
    local sum, n = 0, 0
    for _, p in ipairs(points(size)) do
        local px, py = M.point(x, y, h, p[1], p[2])
        local z = ground(px, py, z0 + 2.5)
        if z == nil then return nil, "uneven" end
        local wing = math.abs(p[1]) > 2.5
        if math.abs(z - z0) > (if wing then tips else body) then return nil, "uneven" end
        local top = ground(px, py, z0 + math.max(7, size.low + 6))
        if top ~= nil and top - z0 > 1.3 then return nil, "built" end
        if not wing then
            sum += z
            n += 1
        end
    end
    return sum / n, nil
end

-- A helicopter goes straight up, so it never stands under a roof, however high, nor with its blades
-- close to a wall. Looked at from far above: the whole turn of the blades and a little round it.
M.SKY, M.BLADES = 60, 2.5 -- metres
function M.open(ground: Ground, x: number, y: number, size: catalog.Size, z: number, rest: () -> ()): boolean
    local reach = math.max(size.w / 2, size.front)
    for _, r in ipairs({ 0, reach * 0.5, reach, reach + 0.8, reach + 1.6, reach + M.BLADES }) do
        for k = 0, if r == 0 then 0 else 11 do
            local a = k * math.pi / 6
            local top = ground(x + math.cos(a) * r, y + math.sin(a) * r, z + M.SKY)
            if top ~= nil and top - z > 2 then return false end
        end
        rest() -- (a ring a frame)
    end
    return true
end

-- The places to try for one of this size, best first.
function M.places(d: places.Hangar, small: boolean): { places.Stand }
    local list = if small then d.two else d.one
    local out = table.clone(list)
    for _, r in ipairs(ROUND) do
        for _, s in ipairs(list) do
            for k = 0, 7 do
                local a = k * math.pi / 4
                table.insert(out, { x = s.x + math.cos(a) * r, y = s.y + math.sin(a) * r, h = s.h })
            end
        end
    end
    return out
end

-- The best free place. `blocked` says whether something stands at a spot, or it was no good before.
-- `rest` is called after each place (gives way a frame). nil and why: "far" or "full".
function M.fit(d: places.Hangar, item: catalog.Item, others: { Other }, ground: Ground, blocked: (Spot) -> boolean, rest: () -> ()): (Spot?, string?)
    for i, s in ipairs(M.places(d, item.small)) do
        local me = { x = s.x, y = s.y, h = s.h, size = item.size }
        local free = true
        for _, o in ipairs(others) do
            if M.touch(me, o, M.GAP) then free = false end
        end
        if free then
            local z, why = M.level(ground, s.x, s.y, s.h, item.size, d.z)
            if why == "far" and i <= #d.two then return nil, "far" end
            if z ~= nil and (not item.heli or M.open(ground, s.x, s.y, item.size, z, rest)) then
                local spot = { x = s.x, y = s.y, z = z, h = math.atan2(math.sin(s.h), math.cos(s.h)) }
                if not blocked(spot) then return spot, nil end
            end
            rest()
        end
    end
    return nil, "full"
end

return M
