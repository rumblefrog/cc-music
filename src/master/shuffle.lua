-- Shuffle the way people expect it (and the way Spotify does it):
--   * spread(): songs by the same artist are spaced out instead of landing in clumps, which pure random
--     order does surprisingly often.
--   * The autoplay "deck": a spread-out order of the whole library that autoplay deals from, so every
--     song plays once before any song repeats. The order and the position in it are saved, so a reboot
--     carries on through the same deck. New songs are slotted into the part not yet played.
local U = require("master.util")
local L = require("master.library")

local S = {}
local ORDER_PATH = U.DIR .. "/shuffle.db"
local POS_PATH = U.DIR .. "/shuffle.pos"

local deck = { order = {}, pos = 1, set = {}, version = -1 }

local function artist_key(a)
    a = (a or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    return a
end

--- A spread-out random order of `items`. artist_of(item) gives the artist ("" = unknown; those are
-- treated as all different). Each artist's songs are spaced evenly across the list, starting at a
-- random offset and nudged a little, then everything is merged by position.
function S.spread(items, artist_of)
    local groups, keys = {}, {}
    for i, it in ipairs(items) do
        local k = artist_key(artist_of(it))
        if k == "" then k = "\0" .. i end
        if not groups[k] then groups[k] = {}; keys[#keys + 1] = k end
        local g = groups[k]
        g[#g + 1] = it
    end
    local placed = {}
    for _, k in ipairs(keys) do
        local g = U.shuffle(groups[k])
        local n = #g
        local offset = math.random() / n
        for i, it in ipairs(g) do
            local jitter = (math.random() - 0.5) * 0.2 / n
            placed[#placed + 1] = { at = (i - 1) / n + offset + jitter, item = it }
        end
    end
    table.sort(placed, function(a, b) return a.at < b.at end)
    local out = {}
    for i, p in ipairs(placed) do out[i] = p.item end
    return out
end

local function song_artist(s) return s.artist end
local function id_artist(id) local s = L.by_id[id]; return s and s.artist or "" end

local function save_order()
    U.save_table(ORDER_PATH, { order = deck.order })
    U.write_file(POS_PATH, tostring(deck.pos))
end
local function save_pos() U.write_file(POS_PATH, tostring(deck.pos)) end

-- Deal a fresh deck. `after` is the song that just played: the new deck won't start with that artist
-- when it can help it.
local function new_deck(after)
    local order = {}
    for i, s in ipairs(S.spread(L.songs, song_artist)) do order[i] = s.id end
    local prev = after and artist_key(id_artist(after)) or ""
    if prev ~= "" and order[1] and artist_key(id_artist(order[1])) == prev then
        for j = 2, #order do
            if artist_key(id_artist(order[j])) ~= prev then
                order[1], order[j] = order[j], order[1]
                break
            end
        end
    end
    deck.order, deck.pos, deck.set = order, 1, {}
    for _, id in ipairs(order) do deck.set[id] = true end
    deck.version = L.version
    save_order()
end

-- Bring the deck in line with the library: slot new songs into the part not yet played.
local function sync()
    if deck.version == L.version then return end
    deck.version = L.version
    local added = false
    for _, s in ipairs(L.songs) do
        if not deck.set[s.id] then
            table.insert(deck.order, math.random(deck.pos, #deck.order + 1), s.id)
            deck.set[s.id] = true
            added = true
        end
    end
    if added then save_order() end
end

function S.load()
    local t = U.load_table(ORDER_PATH)
    deck.order = (t and t.order) or {}
    deck.pos = tonumber(U.read_file(POS_PATH) or "") or 1
    deck.set = {}
    for _, id in ipairs(deck.order) do deck.set[id] = true end
    deck.version = -1
end

--- The song autoplay will play next, without dealing it. Skips songs no longer in the library and
-- `avoid` (the song playing now), and deals a new deck when this one is used up.
function S.peek(avoid)
    if #L.songs == 0 then return nil end
    sync()
    for _ = 1, 2 do
        local last
        while deck.pos <= #deck.order do
            local id = deck.order[deck.pos]
            local s = L.by_id[id]
            if s and id ~= avoid then return s end
            last = id
            deck.pos = deck.pos + 1
        end
        new_deck(avoid or last)
    end
    return L.by_id[deck.order[1]]
end

--- Mark the song at the top of the deck as played.
function S.advance(id)
    if deck.order[deck.pos] == id then
        deck.pos = deck.pos + 1
        save_pos()
    end
end

--- Deal the next song (peek + advance).
function S.next(avoid)
    local s = S.peek(avoid)
    if s then S.advance(s.id) end
    return s
end

--- How far through the deck autoplay is: played, total.
function S.progress()
    sync()
    return math.min(deck.pos - 1, #deck.order), #deck.order
end

--- Shuffle the queue in place with artists spread out.
function S.queue(q)
    local out = S.spread(q, function(e) return id_artist(e.id) end)
    for i = 1, #out do q[i] = out[i] end
    return q
end

return S
