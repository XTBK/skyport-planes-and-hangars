--!strict
-- Planes & Hangars: what is for sale. A new aircraft is one more line here.
--   id: kept in the save, so never change one that is out; it is also the game's model name.
--   pic: its place in the picture sheets (planes_1.png holds 1 to 16, planes_2.png the rest).
--   size: measured on the game's own models, in metres from the aircraft's own point: width (with the
--   rotor's full circle), to the tail, to the nose, and how far the wheels are below it.
-- Not for sale, on purpose: the fighter jet, the armed army helicopters (cargobob, valkyrie), the
-- police helicopter (polmav) and the two toy drones (dzy80, dzy200).

local core = require("hangar/core")
local config = require("hangar/config")

export type Size = { w: number, back: number, front: number, low: number }
export type Item = {
    id: string, name: string, short: string, maker: string, kind: string, price: number, pic: number, words: string,
    small: boolean, -- two of these fit at a hangar
    tier: number, -- 1 goes anywhere, 2 needs a paved airfield for jets, 3 an airport
    heli: boolean,
    floats: boolean, -- may be left on the water
    size: Size,
    key: string,
}

local M = {}

M.RESALE = 0.6 -- of the price, when sold back
M.RECOVER = 0.05 -- of the price, to bring back a wreck or one left far away

local HELI, FLOATS = { helicopter = true }, { dodo = true, seasparrow = true } :: { [string]: boolean }

local function item(pic: number, id: string, name: string, kind: string, tier: number, price: number, size: Size, words: string): Item
    local small = size.w <= 16.5 and tier == 1
    local maker, short = string.match(name, "^(%S+) (.+)$")
    return { id = id, name = name, maker = maker or "", short = short or name, kind = kind, price = if config.TEST then config.TEST_PRICE else price, pic = pic, words = words,
        small = small, tier = tier, heli = HELI[string.lower(kind)] == true, floats = FLOATS[id] == true, size = size,
        key = tostring(vise.mm3_64(id)) }
end

local function size(w: number, back: number, front: number, low: number): Size
    return { w = w, back = back, front = front, low = low }
end

-- Cheapest first.
M.ITEMS = {
    item(1, "duster", "Bottcher Duster", "Biplane", 1, 60000, size(10.5, 5.1, 3.3, 1.72), "Two wings, one seat and the smell of oil."),
    item(2, "mallard", "Lapwing Mallard", "Stunt plane", 1, 85000, size(8.1, 5.0, 2.4, 1.28), "Loops, rolls and regrets. Skip lunch first."),
    item(3, "mammatus", "Lapwing Mammatus", "Propeller", 1, 110000, size(14.8, 7.5, 3.8, 1.18), "You learn on it and never quite sell it."),
    item(4, "duster2", "Lapwing 300-H", "Crop duster", 1, 130000, size(16, 6.2, 4.1, 1.45), "Flies low over somebody else's field."),
    item(5, "seasparrow", "Nagasaki Sea Sparrow", "Helicopter", 1, 150000, size(10.1, 7.3, 5.0, 2.02), "A glass bubble on floats. Lands anywhere."),
    item(6, "dodo", "Mammoth Dodo", "Seaplane", 1, 170000, size(14.6, 6.5, 2.9, 1.83), "Runway or bay, it does not mind."),
    item(7, "maverick", "Buckingham Maverick", "Helicopter", 1, 230000, size(13.5, 8.8, 6.8, 0.82), "The classic. Everyone has had a ride."),
    item(8, "buzzard", "Bottcher Buzzard", "Helicopter", 1, 270000, size(9.7, 6.3, 4.8, 0.89), "Small, quick and in a bad mood."),
    item(9, "crake", "Decker Crake", "Helicopter", 1, 330000, size(10.9, 6.4, 5.4, 1.42), "Quiet, nimble and easy to park."),
    item(10, "216cstreamer", "Lapwing Streamer 216-C", "Twin propeller", 1, 380000, size(19.7, 9.6, 6.3, 2.54), "Two engines, room for the whole crew."),
    item(11, "supervolito", "Buckingham SuperVolito", "Helicopter", 1, 500000, size(10.9, 7.6, 5.4, 1.68), "Leather seats above the traffic."),
    item(12, "swift", "Buckingham Swift", "Helicopter", 1, 620000, size(11.4, 7.3, 5.7, 0.72), "Wheels up, nose down, gone."),
    item(13, "volatus", "Buckingham Volatus", "Helicopter", 1, 780000, size(12.8, 8.3, 6.4, 1.71), "The boardroom, at three thousand feet."),
    item(14, "shamal", "Buckingham Shamal", "Private jet", 2, 950000, size(14.4, 11.1, 9.0, 1.62), "Lunch in Vice City, dinner wherever."),
    item(15, "nimbus", "Lapwing Nimbus", "Private jet", 2, 1200000, size(20.7, 12.6, 8.8, 1.66), "Smoother, with a better class of peanut."),
    item(16, "jet2", "Bottcher 015A", "Airliner", 3, 1500000, size(44, 24.5, 21.5, 3.66), "A whole airliner. Nobody needs one."),
    item(17, "jet", "Bottcher 020", "Airliner", 3, 1850000, size(66.2, 35.7, 35.6, 9.87), "Four engines, two decks, no neighbours."),
} :: { Item }

function M.get(id: string): Item?
    for _, i in ipairs(M.ITEMS) do
        if i.id == id then return i end
    end
    return nil
end

function M.sale(i: Item): number
    return math.floor(i.price * M.RESALE)
end

function M.recover(i: Item): number
    return math.max(1, math.floor(i.price * M.RECOVER))
end

function M.same_model(i: Item, key: string?): boolean
    return key ~= nil and core.key(i.key) == key
end

return M
