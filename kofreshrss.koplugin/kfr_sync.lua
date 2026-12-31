local json = require("rapidjson")
local tr = require("kfr_i18n")
local M = {}
local state = "user/-/state/com.google/"

local function encode(s)
    return (s:gsub("([^%w_.~-])", function(c) return string.format("%%%02X", c:byte()) end))
end

function M.login(request, endpoint, user, password)
    local data = request(endpoint .. "/accounts/ClientLogin", nil,
        "Email=" .. encode(user) .. "&Passwd=" .. encode(password))
    local auth = ("\n" .. data):match("\nAuth=([^\r\n]+)")
    if not auth then error(tr("Check the username and the API password."), 0) end
    return auth
end

-- itemRefs are decimal strings, content IDs are hexadecimal Google Reader tags.
local function decimal(id)
    id = tostring(id)
    if id:match("^%d+$") then return id end
    local hex = assert(id:match("/item/(%x+)$"))
    assert(#hex <= 16)
    local n = 0ULL
    for digit in hex:gmatch(".") do n = n * 16 + tonumber(digit, 16) end
    return tostring(n):match("^%d+")
end

function M.set(db, id, key, value)
    local row = assert(db.items[id])
    if row[key] == value then return end
    row[key] = value
    row["pending_" .. key] = true
end

local function params(ids)
    local out = {}
    for _, id in ipairs(ids) do out[#out+1] = "i=" .. id end
    return table.concat(out, "&")
end

function M.sync(db, request, token, save, save_body, progress, forget)
    local function api(path, form)
        return request(db.endpoint .. "/reader/api/0/" .. path, token, form)
    end
    local function get(path, form)
        return assert(json.decode(api(path, form)))
    end
    local feeds, folders, icons = {}, {}, {}
    for _, f in ipairs(assert(get("subscription/list?output=json").subscriptions)) do
        feeds[f.id] = f.title or f.id
        local category = type(f.categories) == "table" and f.categories[1]
        folders[f.id] = category and category.label or nil
        icons[f.id] = type(f.iconUrl) == "string" and f.iconUrl or nil
    end
    local csrf
    for _, key in ipairs({"read", "starred"}) do
        for _, value in ipairs({true, false}) do
            local ids = {}
            local function send()
                csrf = csrf or api("token"):match("^%s*(%S+)")
                local form = "T=" .. encode(assert(csrf)) .. (value and "&a=" or "&r=")
                    .. encode(state .. key) .. "&" .. params(ids)
                if not api("edit-tag", form):match("^%s*OK%s*$") then
                    error(tr("FreshRSS did not confirm the changes."), 0)
                end
                for _, id in ipairs(ids) do db.items[id]["pending_" .. key] = nil end
                ids = {}
                save()
            end
            for id, row in pairs(db.items) do
                if row["pending_" .. key] and row[key] == value then
                    ids[#ids+1] = id
                    if #ids == 100 then send() end
                end
            end
            if #ids > 0 then send() end
        end
    end
    local wanted, queued = {}, {}
    local function ids(stream, unread, recent)
        local found, pages, cursor = {}, {}, ""
        repeat
            assert(not pages[cursor], "Repeated page")
            pages[cursor] = true
            local path = "stream/items/ids?output=json&s=" .. state .. stream
                .. (unread and "&xt=" .. state .. "read" or "")
                .. (recent and "&n=200" or "&n=5000")
                .. (cursor == "" and "" or "&c=" .. encode(cursor))
            local result = get(path)
            for _, ref in ipairs(assert(result.itemRefs)) do
                local id = decimal(ref.id)
                found[id] = true
                if not db.items[id] and not queued[id] then
                    wanted[#wanted+1] = id
                    queued[id] = true
                end
            end
            cursor = result.continuation
        until recent or type(cursor) ~= "string" or cursor == ""
        return found
    end
    local unread = ids("reading-list", true)
    local starred = ids("starred")
    local recent = ids("reading-list", false, true)
    db.feeds, db.folders, db.icons = feeds, folders, icons
    for id, row in pairs(db.items) do
        -- Old read stories leave the device, which keeps the index small.
        if not feeds[row.feed] or not (unread[id] or starred[id] or recent[id]) then
            db.items[id] = nil
            if forget then forget(id) end
        else
            row.read = not unread[id]
            row.starred = starred[id] or false
        end
    end
    save()
    local added = 0
    -- Limit per sync to avoid long blocking sessions on e-readers.
    local limit = math.min(#wanted, 200)
    for i = 1, limit, 20 do
        if progress then progress(i, limit) end
        local batch = {}
        for j = i, math.min(i+19, limit) do batch[#batch+1] = wanted[j] end
        local page = get("stream/items/contents?output=json", params(batch))
        for _, item in ipairs(assert(page.items)) do
            local id = decimal(item.id)
            local feed = item.origin and item.origin.streamId
            if queued[id] and feeds[feed] then
                local content = item.summary or item.content or {}
                local link = (item.alternate or {})[1] or {}
                local excerpt = save_body(id, content.content or "")
                db.items[id] = {
                    id=id, feed=feed, title=item.title or "", link=link.href or "",
                    date=tonumber(item.published) or 0, read=not unread[id], starred=starred[id] or false,
                    excerpt=excerpt,
                }
                added = added + 1
            end
        end
        save()
    end
    return added, #wanted - added
end

return M
