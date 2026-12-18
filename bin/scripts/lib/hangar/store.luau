--!strict
-- Planes & Hangars: what is owned. It is kept inside the player's own story save, next to the
-- money that paid for it: loading an older save gives back both the money and the empty stand.

local core = require("hangar/core")

-- What was put on an aircraft: the number of each choice (paint.luau), nil for none.
export type Fit = { [string]: number? }
local FIT = { "look", "hull", "trim", "wrap", "art", "flight", "engine", "strong", "seat", "third" } -- in the save in this order; new ones last

export type Owned = {
    n: number, -- its number in this save
    item: string, hangar: string,
    x: number, y: number, z: number, h: number, -- its stand
    lost: boolean, -- wrecked: it can be repaired for a fee
    out: boolean, -- left or taken far from their hangars: x, y, z is where it was last
    wait: boolean, -- not parked yet: put at its hangar when the player comes near
    fit: Fit,
    who: string?, -- "j" or "l": who bought it
}

local M = {}

local NAME = "Planes and Hangars"
local VERSION = "1"
M.MAX = 20 -- 4096 bytes is what a save gives us; an aircraft takes about 80

local list: { Owned } = {}
local next_n = 1
local gen = -1
local hangars: { string } = {} -- the hangars bought
local pending = false

local function fit_words(fit: Fit): string
    local out = {}
    for i, id in ipairs(FIT) do out[i] = if fit[id] ~= nil then tostring(fit[id]) else "" end
    return (table.concat(out, ","):gsub(",+$", ""))
end

local function read_fit(s: string?): Fit
    local out: Fit = {}
    if s ~= nil and s ~= "" then
        for i, w in ipairs(string.split(s, ",")) do
            if FIT[i] ~= nil then out[FIT[i]] = tonumber(w) end
        end
    end
    return out
end

local function encode(): string
    local out = { VERSION .. ";" .. next_n .. ";" .. table.concat(hangars, ",") }
    for _, o in ipairs(list) do
        table.insert(out, string.format("%d;%s;%s;%.2f;%.2f;%.2f;%.3f;%d", o.n, o.item, o.hangar, o.x, o.y, o.z, o.h,
            if o.out then 3 elseif o.lost then 1 elseif o.wait then 2 else 0) .. (if next(o.fit) ~= nil then ";" .. (o.who or "") .. ";" .. fit_words(o.fit)
                elseif o.who ~= nil then ";" .. o.who else ""))
    end
    return table.concat(out, "\n")
end

-- Returns false for words it cannot read, so they are never written over.
local function decode(s: string): boolean
    local lines = string.split(s, "\n")
    local head = string.split(lines[1], ";")
    if head[1] ~= VERSION then return false end
    local got: { Owned } = {}
    local top = tonumber(head[2]) or 1
    for i = 2, #lines do
        local f = string.split(lines[i], ";")
        local n, x, y, z, h = tonumber(f[1]), tonumber(f[4]), tonumber(f[5]), tonumber(f[6]), tonumber(f[7])
        if n == nil or x == nil or y == nil or z == nil or h == nil then return false end
        table.insert(got, { n = n, item = f[2], hangar = f[3], x = x, y = y, z = z, h = h, lost = f[8] == "1", wait = f[8] == "2", out = f[8] == "3",
            fit = read_fit(f[10]), who = if f[9] == "j" or f[9] == "l" then f[9] else nil })
        top = math.max(top, n + 1)
    end
    hangars = {}
    for _, id in ipairs(string.split(head[3] or "", ",")) do
        if id ~= "" then table.insert(hangars, id) end
    end
    list, next_n = got, top
    return true
end

M.encode, M.decode = encode, decode -- (for the tests)

-- Reads the save. Returns ready (it may be used now) and loaded (another save came in, so
-- everything in the world is to be forgotten).
function M.sync(): (boolean, boolean)
    if vise.gameui == nil or vise.gameui.save_get == nil then return false, false end
    local ok, g, text, why = pcall(vise.gameui.save_get, NAME)
    if not ok or type(g) ~= "number" then
        core.log_once("save", "the story save cannot be used: " .. tostring(if ok then text else g))
        return false, false
    end
    if g == gen then return true, false end
    if why == "not_read" then
        core.log_once("unread " .. g, "this save could not be read; buying is off until the next load")
        return false, false
    end
    list, next_n, hangars, pending = {}, 1, {}, false
    if type(text) == "string" and not decode(text) then
        core.log_once("bad " .. g, "this save holds data of another version; it is left as it is")
        return false, false
    end
    gen = g
    core.log(string.format("save %d: %d owned, %d hangars bought", g, #list, #hangars))
    return true, true
end

-- Hands the list to the game, which puts it into every save made from now on.
function M.write(): boolean
    local ok, done, why = pcall(vise.gameui.save_set, NAME, gen, encode())
    pending = not (ok and done == true)
    if pending then core.log_once("write " .. tostring(why), "save not taken yet: " .. tostring(if ok then why else done)) end
    return not pending
end

function M.flush()
    if pending then M.write() end
end

function M.has_hangar(id: string): boolean
    return table.find(hangars, id) ~= nil
end

function M.set_hangar(id: string, mine: boolean)
    local i = table.find(hangars, id)
    if mine and i == nil then table.insert(hangars, id) elseif not mine and i ~= nil then table.remove(hangars, i) end
    M.write()
end

function M.all(): { Owned }
    return list
end

function M.at(hangar: string): { Owned }
    local out = {}
    for _, o in ipairs(list) do
        if o.hangar == hangar then table.insert(out, o) end
    end
    return out
end

function M.add(item: string, hangar: string, x: number, y: number, z: number, h: number, wait: boolean): Owned
    local o: Owned = { n = next_n, item = item, hangar = hangar, x = x, y = y, z = z, h = h, lost = false, wait = wait, out = false, fit = {}, who = core.who() }
    next_n += 1
    table.insert(list, o)
    M.write()
    return o
end

function M.remove(o: Owned)
    local i = table.find(list, o)
    if i ~= nil then table.remove(list, i) end
    M.write()
end

return M
