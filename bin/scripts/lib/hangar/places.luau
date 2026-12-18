--!strict
-- Planes & Hangars: the hangars. x, y, z is on foot in front of the hangar: its sign, its map icon
-- and its waypoint. Every place was worked out from the game's own map (ground height, buildings,
-- fences and other standing things), not stood on.

local config = require("hangar/config")

-- Where an aircraft stands: its own point on the map and its heading (radians, nose to -sin h, cos h).
export type Stand = { x: number, y: number, h: number }
export type Hangar = { id: string, name: string, area: string, x: number, y: number, z: number, price: number,
    tier: number, -- the biggest it takes: 1 light aircraft and helicopters, 2 jets, 3 airliners
    one: { Stand }, -- for something that takes the whole hangar
    two: { Stand }, -- for two small ones
}

local M = {}

local function hangar(id: string, name: string, area: string, x: number, y: number, z: number, price: number, tier: number,
    one: { Stand }, two: { Stand }): Hangar
    return { id = id, name = name, area = area, x = x, y = y, z = z, tier = tier, one = one, two = two,
        price = if config.TEST then config.TEST_HANGAR_PRICE else price }
end

local function at(x: number, y: number, h: number): Stand
    return { x = x, y = y, h = h }
end

-- The ids are kept in the save, so never change one.
M.HANGARS = {
    -- paved ground on both sides of the old north-south runway, noses to the runway
    hangar("southpoint", "Southpoint Airfield", "Near the Keys", -2756, -4247, 1.28, 5500, 1,
        { at(-2800, -4259, 4.7124) }, { at(-2763, -4256, 1.5708), at(-2800, -4259, 4.7124) }),
    -- beside the dirt strip, noses to the strip
    hangar("kelly", "Kelly County Airfield", "Kelly County", -4330, 5568, 108.17, 4000, 1,
        { at(-4288, 5563, 3.1416) }, { at(-4288, 5563, 3.1416), at(-4312, 5561, 3.1416) }),
    -- on the paved apron between the open hangar and the runway
    hangar("edwards", "Edwards Airport", "Watson Bay", -5897, -2436, 1.69, 8500, 2,
        { at(-5884, -2432, -2.498) }, { at(-5890, -2424, -0.927), at(-5873, -2449, -0.927) }),
    -- the private apron of Vice City International, nose to the taxiway
    hangar("vcia", "Vice City Airport", "Vice City", -2597, -94, 3.26, 12000, 3,
        { at(-2557, -113, 2.868) }, { at(-2557, -108, 2.868), at(-2499.5, -131, 2.868) }),
} :: { Hangar }

M.TAKES = { "Light planes and helicopters", "Up to private jets", "Up to airliners" }

function M.get(id: string): Hangar?
    for _, d in ipairs(M.HANGARS) do
        if d.id == id then return d end
    end
    return nil
end

return M
