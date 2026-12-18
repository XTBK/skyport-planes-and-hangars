--!strict
-- Planes & Hangars: buying, selling, moving and bringing back aircraft, and buying hangars.
-- Nothing here waits. Each returns done and the words for the player.

local core = require("hangar/core")
local catalog = require("hangar/catalog")
local places = require("hangar/places")
local store = require("hangar/store")
local cash = require("hangar/cash")
local garage = require("hangar/garage")

local M = {}
M.NEW = garage.NEW

-- ---------------------------------------------------------------------------
-- Room: a hangar holds one big aircraft, or two small ones
-- ---------------------------------------------------------------------------
function M.mine(d: places.Hangar): boolean
    return store.has_hangar(d.id)
end

M.room = garage.room

-- "Empty", "Full", "Room for 1 more small one"
function M.holds(d: places.Hangar): string
    local full, small = 0, 0
    for _, o in ipairs(store.at(d.id)) do
        local item = catalog.get(o.item)
        if item ~= nil and item.small then small += 1 else full += 1 end
    end
    if full + small == 0 then return "Empty" end
    return if full == 0 and small == 1 then "Room for 1 more small one" else "Full"
end

local function can_pay(price: number): string?
    local total = cash.total()
    if total == nil then return "Your money cannot be read right now. Try again." end
    if total < price then return "You need " .. core.money(price) .. ". You have " .. core.money(total) .. "." end
    return nil
end

local function owned(o: store.Owned): boolean
    return table.find(store.all(), o) ~= nil
end

-- Why one of this kind cannot go to that hangar now (nil: it can).
function M.no_hangar(d: places.Hangar, item: catalog.Item): string?
    if not M.mine(d) then return "You do not own " .. d.name .. "." end
    if item.tier > d.tier then return "It is too big for " .. d.name .. "." end
    if not garage.room(d, item) then return d.name .. " is full." end
    if garage.no_place(d, item) then return "There is no room for it at " .. d.name .. " now." end
    return nil
end

-- ---------------------------------------------------------------------------
-- Hangars
-- ---------------------------------------------------------------------------
function M.buy_hangar(d: places.Hangar): (boolean, string)
    if M.mine(d) then return false, d.name .. " is already yours." end
    local no = can_pay(d.price)
    if no ~= nil then return false, no end
    if not cash.take(d.price) then return false, "The payment failed. Nothing was charged." end
    store.set_hangar(d.id, true)
    core.log(string.format("hangar %s bought for %d", d.id, d.price))
    return true, d.name .. " is yours."
end

function M.hangar_pays(d: places.Hangar): number
    return math.floor(d.price * catalog.RESALE)
end

function M.sell_hangar(d: places.Hangar): (boolean, string)
    if not M.mine(d) then return false, d.name .. " cannot be sold." end
    if #store.at(d.id) > 0 then return false, "Move or sell what is parked there first." end
    local paid = M.hangar_pays(d)
    if not cash.give(paid) then return false, "The payment did not go through. You still own it." end
    store.set_hangar(d.id, false)
    core.log(string.format("hangar %s sold for %d", d.id, paid))
    return true, d.name .. " sold for " .. core.money(paid) .. "."
end

-- ---------------------------------------------------------------------------
-- Aircraft
-- ---------------------------------------------------------------------------
function M.buy(item: catalog.Item, d: places.Hangar): (boolean, string)
    if #store.all() >= store.MAX then return false, "You own " .. store.MAX .. " aircraft. Sell one first." end
    local no = M.no_hangar(d, item) or can_pay(item.price)
    if no ~= nil then return false, no end
    if not cash.take(item.price) then return false, "The payment failed. Nothing was charged." end
    local o = store.add(item.id, d.id, d.x, d.y, d.z, M.NEW, true)
    garage.ordered(o)
    core.notice(item.name .. " bought", "It is being flown to " .. d.name .. " and parked there.", 8)
    core.log(string.format("bought %s for %d, to %s", item.id, item.price, d.id))
    return true, "Yours! On its way to " .. d.name .. "."
end

-- What selling it pays: all of it back while it was never delivered, nothing for a wreck.
function M.pays(o: store.Owned, item: catalog.Item): number
    if o.lost and o.out then return math.max(0, catalog.sale(item) - catalog.recover(item)) end -- left out: less the fee
    if o.lost then return 0 end
    return if o.wait and o.h == M.NEW then item.price else catalog.sale(item)
end

function M.sell(o: store.Owned, item: catalog.Item): (boolean, string)
    local ped = core.player()
    if ped == nil or not owned(o) then return false, "It is not yours any more." end
    if not garage.put_away(o, ped) then return false, "Get out of the " .. item.name .. " first." end
    local paid = M.pays(o, item)
    if paid > 0 and not cash.give(paid) then return false, "The payment did not go through. You still own it." end
    store.remove(o)
    core.log(string.format("sold %s for %d", item.id, paid))
    if paid == 0 then return true, item.name .. " scrapped. Its place is free." end
    return true, item.name .. " sold for " .. core.money(paid) .. "."
end

function M.recover(o: store.Owned, item: catalog.Item): (boolean, string)
    local ped = core.player()
    if ped == nil or not owned(o) or not (o.lost or o.out) then return false, "It is at its hangar." end
    if garage.in_use(o, ped) then return false, "Get out of the " .. item.name .. " first." end
    local fee = catalog.recover(item)
    local no = can_pay(fee)
    if no ~= nil then return false, no end
    if not cash.take(fee) then return false, "The payment failed. Nothing was charged." end
    garage.put_away(o, ped)
    local out = o.out
    o.lost, o.out, o.wait = false, false, true
    garage.fresh(o)
    store.write()
    local d = places.get(o.hangar)
    return true, (if out then "Brought back to " else "Repaired, at ") .. (if d ~= nil then d.name else "its hangar") .. "."
end

function M.move(o: store.Owned, item: catalog.Item, d: places.Hangar): (boolean, string)
    local ped = core.player()
    if ped == nil or not owned(o) or o.lost then return false, "It cannot be moved now." end
    if o.out then return false, "Fly it home first, or have it brought back." end
    local no = M.no_hangar(d, item)
    if no ~= nil then return false, no end
    if not garage.put_away(o, ped) then return false, "Get out of the " .. item.name .. " first." end
    o.hangar, o.wait = d.id, true
    garage.fresh(o)
    store.write()
    return true, item.short .. " moved to " .. d.name .. "."
end

return M
