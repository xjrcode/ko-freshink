local WidgetContainer = require("ui/widget/container/widgetcontainer")
local List = require("kfr_list")
local Menu = require("ui/widget/menu")
local Notification = require("ui/widget/notification")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local NetworkMgr = require("ui/network/manager")
local DataStorage = require("datastorage")
local util = require("util")
local json = require("rapidjson")
local lfs = require("libs/libkoreader-lfs")
local http = require("kfr_http")
local sync = require("kfr_sync")
local book = require("kfr_book")
local full = require("kfr_full")
local photo = require("kfr_photo")
local plain = require("kfr_text").plain
local tr = require("kfr_i18n")

local Plugin = WidgetContainer:extend{name="kofreshrss", is_doc_only=false}
local index = DataStorage:getSettingsDir() .. "/kofreshrss.json"
local root = DataStorage:getFullDataDir() .. "/kofreshrss/"
-- The plugin was first called AndNewsWire. Take over its session and articles.
-- When they cannot be moved, go on using them where they are.
local function adopt()
    local old_index = DataStorage:getSettingsDir() .. "/andnewswire.json"
    local old_root = DataStorage:getFullDataDir() .. "/andnewswire/"
    if lfs.attributes(index) or not lfs.attributes(old_index) then return end
    local moved = not lfs.attributes(old_root) or os.rename(old_root:sub(1, -2), root:sub(1, -2))
    if not moved then index, root = old_index, old_root
    elseif not os.rename(old_index, index) then index = old_index end
end

local db, token
-- What the list shows, kept while an article is open: the same stories in the
-- same order even after they are read.
local view = {filter="unread", first=1}

local function read(path)
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a")
    f:close()
    return assert(data)
end

local function write(path, data)
    local f = assert(io.open(path .. ".tmp", "wb"))
    local ok = f:write(data)
    local closed = f:close()
    assert(ok and closed and os.rename(path .. ".tmp", path))
end

local function save()
    db.token = db.remember and token or nil
    write(index, assert(json.encode(db)))
end

local function cache(id)
    assert(db.folder:match("^%d+$") and id:match("^%d+$"))
    return root .. db.folder .. "/" .. id
end

local function info(text)
    UIManager:show(InfoMessage:new{text=text})
end

local function run(message, fn)
    local busy
    local function progress(text)
        if busy then UIManager:close(busy) end
        busy = InfoMessage:new{text=text}
        UIManager:show(busy)
        UIManager:forceRePaint()
    end
    if message then progress(message) end
    local ok, result = pcall(fn, progress)
    if busy then UIManager:close(busy) end
    if not ok then
        local err = tostring(result)
        info(err:find("%.lua:") and tr("The operation could not be completed. Check the API and the free space.") or err)
    end
    return ok, result
end

function Plugin:init()
    if not db then
        adopt()
        if lfs.attributes(index) then
            local ok, data = pcall(function() return assert(json.decode(read(index))) end)
            if not ok or type(data) ~= "table" or not data.items or not data.feeds then
                info(tr("KO FreshInk settings could not be read. The file kofreshrss.json was kept."))
                return
            end
            db, token = data, data.token
        else
            db = {items={}, feeds={}, scroll=true}
        end
    end
    tr.choice = db.language
    self.article = self.ui.document and self:articleId(self.ui.document.file)
    if self.ui.document then view.reading = self.article
    elseif view.reading then
        view.reading = nil
        UIManager:nextTick(function() self:back() end)
    end
    self.ui.menu:registerToMainMenu(self)
    require("dispatcher"):registerAction("kofreshrss", {
        category="none", event="KOFreshRSS", title="KO FreshInk", general=true,
    })
end

-- Articles are opened from our own folder, whatever symbolic links lead there.
function Plugin:articleId(file)
    if not db.folder then return end
    local id = file:match("/%a+/" .. db.folder .. "/(%d+)%-[%a-]+%.epub$")
    return id and db.items[id] and id
end

-- All but the first four come from earlier versions.
local suffixes = {"-story", "-story-pictures", "-full-story", "-full-story-pictures",
    "-page", "-pictures", "-full-page", "-full-pictures",
    "-text", "-photos", "-original-text", "-original-photos", "-original-page", "-original-pictures"}

local function forget(id)
    local base = cache(id)
    os.remove(base .. ".html")
    os.remove(base .. "-full.html")
    os.remove(base .. "-thumb.jpg")
    for _, suffix in ipairs(suffixes) do
        os.remove(base .. suffix .. ".epub")
        if lfs.attributes(base .. suffix .. ".sdr", "mode") == "directory" then
            require("ffi/util").purgeDir(base .. suffix .. ".sdr")
        end
    end
end

local function headline(row)
    local title = plain(row.title)
    return title ~= "" and title or tr("Untitled")
end

local function describe(row)
    return (db.feeds[row.feed] or "") .. "  ·  " .. os.date("%d/%m/%y %H:%M", row.date)
end

local function logo(feed)
    assert(db.folder:match("^%d+$"))
    return root .. db.folder .. "/logo-" .. feed:gsub("%W", "_") .. ".png"
end

-- What goes above the title of an article.
local function head(row)
    local picture = db.logo and lfs.attributes(logo(row.feed)) and read(logo(row.feed)) or nil
    return {source=describe(row), logo=db.logo, picture=picture}
end

-- Cut on a character boundary.
local function excerpt(html)
    local text = plain(html:sub(1, 6000))
    if #text <= 400 then return text end
    return (text:sub(1, 400):gsub("[\192-\255][\128-\191]*$", ""))
end

function Plugin:download()
    if not token then return self:login() end
    NetworkMgr:runWhenConnected(function()
        local ok, result = run(tr("Syncing FreshRSS…"), function(progress)
            util.makePath(root .. db.folder)
            local open = self.article
            local kept = open and db.items[open]
            local added, left = sync.sync(db, http.request, token, save, function(id, html)
                write(cache(id) .. ".html", html)
                return excerpt(html)
            end, function(i, total)
                progress(tr("Downloading articles… %d / %d", i, total))
            end, function(id) if id ~= open then forget(id) end end)
            if kept and not db.items[open] then db.items[open] = kept; save() end
            if db.logo then self:logos(progress) end
            if (db.photos or 0) > 0 then self:thumbnails(progress) end
            return tr("New articles: %d", added) .. (left > 0 and
                "\n" .. tr("Remaining: %d. Sync again to continue.", left) or "")
        end)
        view.ids, view.first = nil, 1
        if not self.article then self:show() end
        if ok then info(result) end
    end)
end

-- Logos of the feeds. An address that was tried is not asked for again.
function Plugin:logos(progress)
    db.tried = db.tried or {}
    local server = db.endpoint:match("^%a+://[^/]+") .. "/"
    local failures, told = 0, false
    for feed, address in pairs(db.icons or {}) do
        if db.feeds[feed] and db.tried[feed] ~= address then
            if not told then progress(tr("Downloading logos…")); told = true end
            -- Only the server itself may be without HTTPS, and only it gets the session.
            local own = address:sub(1, #server) == server
            local target = own and address or http.secure(address)
            local ok, result = true, nil
            if target then ok, result = pcall(http.request, target, own and token or nil, nil, 1024*1024) end
            if ok or tostring(result):find("HTTP %d") then
                if ok and result then pcall(photo.logo, result, logo(feed)) end
                db.tried[feed] = address
                failures = 0
            else
                failures = failures + 1
                if failures == 3 then break end
            end
        end
    end
    save()
end

function Plugin:toggleLogo()
    run(nil, function() db.logo = not db.logo; save() end)
    if not db.logo or not token then return end
    -- The addresses come with a sync, which also gets the logos.
    if not db.icons then return self.article and info(tr("The logos will arrive with the next sync.")) or self:download() end
    NetworkMgr:runWhenConnected(function()
        run(nil, function(progress) self:logos(progress) end)
    end)
end

-- Photographs for the list, newest first. A story without one is not asked for again.
function Plugin:thumbnails(progress)
    local rows, failures = {}, 0
    for _, row in pairs(db.items) do
        if row.photo == nil and (not row.read or row.starred) then rows[#rows+1] = row end
    end
    table.sort(rows, function(a,b) return a.date > b.date end)
    local total = math.min(#rows, 100)
    for i = 1, total do
        local row = rows[i]
        if i % 5 == 1 then progress(tr("Downloading photographs… %d / %d", i, total)) end
        local found, html = pcall(read, cache(row.id) .. ".html")
        local address = found and book.photo(html, row.link)
        if not address then row.photo = false
        else
            local ok, result = pcall(http.request, address, nil, nil, 3*1024*1024)
            if ok then
                local good, stored = pcall(photo.store, result, cache(row.id) .. "-thumb.jpg")
                row.photo = good and stored or false
                failures = 0
            elseif tostring(result):find("HTTP %d") then row.photo = false
            else
                -- Without an answer, try again another day. Give up when the network is gone.
                failures = failures + 1
                if failures == 3 then break end
            end
        end
    end
    save()
end

function Plugin:choosePhotos(list)
    local dialog
    local buttons = {}
    for size, text in ipairs({tr("Hidden"), tr("Small"), tr("Large")}) do
        size = size - 1
        buttons[size+1] = {{text=((db.photos or 0) == size and "● " or "") .. text, callback=function()
            UIManager:close(dialog)
            local before = db.photos or 0
            run(nil, function() db.photos = size; save() end)
            local function redraw()
                if not list then return end
                list.photos = size
                list:refresh()
            end
            if before > 0 or size == 0 or not token then return redraw() end
            NetworkMgr:runWhenConnected(function()
                run(tr("Downloading photographs…"), function(progress) self:thumbnails(progress) end)
                redraw()
            end)
        end}}
    end
    dialog = ButtonDialog:new{title=tr("Photographs in the list"), buttons=buttons}
    UIManager:show(dialog)
end

function Plugin:chooseLanguage(list)
    local dialog
    local buttons = {}
    -- 1 follows KOReader. db.language stays empty in that case.
    for i, code in ipairs({"system", "ca", "es", "en"}) do
        local value = i > 1 and code or nil
        buttons[i] = {{text=(db.language == value and "● " or "") .. (tr.names[code] or tr("Same as KOReader")),
            callback=function()
                UIManager:close(dialog)
                run(nil, function() db.language = value; tr.choice = value; save() end)
                if list then self:show() end
            end}}
    end
    dialog = ButtonDialog:new{title=tr("Language"), buttons=buttons}
    UIManager:show(dialog)
end

function Plugin:login()
    local dialog
    local function connect()
        local fields = dialog:getFields()
        -- The on-screen keyboard makes stray spaces easy to miss.
        for i = 1, 2 do fields[i] = fields[i]:gsub("^%s+", ""):gsub("%s+$", "") end
        fields[3] = fields[3]:gsub("%c", "")
        local endpoint = fields[1]:gsub("/+$", "")
        if not http.valid(endpoint, true) or endpoint:find("?",1,true) or fields[2]=="" or fields[3]=="" then
            return info(tr("Enter an address that starts with https:// or http://, the username and the API password."))
        end
        if not endpoint:match("/api/greader%.php$") then endpoint = endpoint .. "/api/greader.php" end
        if db.endpoint and (db.endpoint ~= endpoint or db.user ~= fields[2]) then
            return info(tr("Disconnect the current account before changing it."))
        end
        local function start()
            UIManager:close(dialog)
            NetworkMgr:runWhenConnected(function()
                local ok = run(tr("Connecting to FreshRSS…"), function()
                    token = sync.login(http.request, endpoint, fields[2], fields[3])
                    db.endpoint, db.user = endpoint, fields[2]
                    db.folder = db.folder or tostring(os.time())
                    save()
                end)
                if not ok then return end
                if db.remember then return self:download() end
                UIManager:show(ConfirmBox:new{
                    text=tr("Save the session on this device? It is stored unencrypted. Otherwise you will need the password each time you open KOReader."),
                    ok_text=tr("Save"), cancel_text=tr("Do not save"),
                    ok_callback=function()
                        run(nil, function() db.remember = true; save() end)
                        self:download()
                    end,
                    cancel_callback=function() self:download() end,
                })
            end)
        end
        if http.valid(endpoint) then return start() end
        UIManager:show(ConfirmBox:new{
            text=tr("This address does not use HTTPS. Anyone on the network could read your password and take over the account. Go on only if you trust the whole network, such as your home network or a VPN."),
            ok_text=tr("Connect anyway"), ok_callback=start,
        })
    end
    dialog = MultiInputDialog:new{
        title="FreshRSS",
        fields={
            {text=db.endpoint or "", hint="https://example.org/freshrss"},
            {text=db.user or "", hint=tr("Username")},
            {text="", hint=tr("API password"), text_type="password"},
        },
        buttons={{
            {text=tr("Cancel"), id="close", callback=function() UIManager:close(dialog) end},
            {text=tr("Connect"), callback=connect},
        }},
        -- Enter moves to the next field and connects from the last one.
        enter_callback=function()
            local next_field = dialog.input_fields[dialog.focused_field_idx + 1]
            if next_field then dialog:onSwitchFocus(next_field) else connect() end
        end,
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Whether a tap shows the full text: the one shown last time or, for a new story, what the option says.
local function prefersFull(row)
    if row.full == nil then return db.fulltext and http.secure(row.link) ~= nil end
    return row.full
end

-- The article in the page of the story, or in the one it comments on.
local function fetchFull(row)
    local function fetch(address) return full.extract(http.page(address)) end
    local original = full.original(read(cache(row.id) .. ".html"), row.link)
    if not original then return fetch(http.secure(row.link)) end
    local got, html = pcall(fetch, http.secure(row.link))
    return got and html or fetch(original)
end

-- With whole, shows the text of the page instead of the one in the feed.
function Plugin:open(row, whole)
    local saved = cache(row.id) .. "-full.html"
    local remember = whole ~= nil
    if whole == nil then
        whole = prefersFull(row)
        if whole and row.full == nil and not lfs.attributes(saved) then
            -- Nobody asked for this page, so without it the text of the feed opens and nothing is announced.
            whole = false
            if NetworkMgr:isConnected() then
                run(tr("Getting the full text…"), function()
                    local got, html = pcall(fetchFull, row)
                    if not got then return end -- Try again the next time.
                    whole = html ~= nil and #plain(html) > #plain(read(cache(row.id) .. ".html"))
                    if whole then write(saved, html) end
                    remember = true
                end)
            end
        end
    end
    if whole and not lfs.attributes(saved) then
        if not NetworkMgr:isConnected() then
            return NetworkMgr:runWhenConnected(function() self:open(row, true) end)
        end
        if not run(tr("Getting the full text…"), function()
            local html = fetchFull(row)
            if not html then error(tr("No article was found in the page. The site may need JavaScript or a subscription."), 0) end
            write(saved, html)
        end) then return end
    end
    local ok, path = run(tr("Preparing the article…"), function()
        local base = cache(row.id) .. (whole and "-full" or "")
        local photos, simple = base .. "-story-pictures.epub", base .. "-story.epub"
        local above = head(row)
        local function ready(path)
            book.update(path, row, db.feeds[row.feed], whole, above)
            return path
        end
        if db.images and lfs.attributes(photos) then return ready(photos) end
        local fetch = db.images and NetworkMgr:isConnected() and http.request or nil
        if not fetch and lfs.attributes(simple) then return ready(simple) end
        local html = read(base .. ".html")
        local target = fetch and photos or simple
        local count = book.create(target, row, db.feeds[row.feed], html, fetch, whole, above)
        if fetch and count == 0 then
            assert(os.rename(target, simple))
            return simple
        end
        return target
    end)
    if not ok then return end
    run(nil, function() if remember then row.full = whole end; sync.set(db, row.id, "read", true); save() end)
    if self.list then UIManager:close(self.list); self.list = nil end
    if self.ui.document then
        local old = self.article and self.ui.document.file
        self.ui:switchDocument(path)
        if old and old ~= path then require("readhistory"):removeItemByPath(old) end
    else
        view.home = self.ui.file_chooser and self.ui.file_chooser.path
        self.ui:openFile(path)
    end
end

-- Change the star of the open article and draw it again.
function Plugin:star()
    local row = db.items[self.article]
    if not self:toggle(row.id, "starred") then return end
    self.ui:reloadDocument(function(path)
        run(nil, function()
            book.update(path, row, db.feeds[row.feed], path:find("-full-", 1, true) ~= nil, head(row))
        end)
    end, true)
    Notification:notify(row.starred and tr("Added to favorites") or tr("Removed from favorites"))
end

-- Back from an article: restore the file browser folder and the list position,
-- and keep articles out of the book history.
function Plugin:back()
    local history = require("readhistory")
    for i = #history.hist, 1, -1 do
        if self:articleId(history.hist[i].file) then history:removeItem(history.hist[i], i) end
    end
    local chooser = self.ui.file_chooser
    local home = view.home or G_reader_settings:readSetting("home_dir") or require("device").home_dir
    if chooser and home and lfs.attributes(home, "mode") == "directory" then chooser:changeToPath(home) end
    self:show()
end

function Plugin:query()
    local rows = {}
    for id, row in pairs(db.items) do
        local folder = (db.folders or {})[row.feed]
        if (not view.feed or row.feed == view.feed) and (not view.folder or folder == view.folder)
            and (view.filter ~= "unread" or not row.read) and (view.filter ~= "starred" or row.starred) then
            rows[#rows+1] = row
        end
    end
    table.sort(rows, function(a,b)
        if a.date == b.date then return a.id > b.id end
        return a.date > b.date
    end)
    view.ids = {}
    for i, row in ipairs(rows) do view.ids[i] = row.id end
end

function Plugin:toggle(id, key)
    return (run(nil, function()
        sync.set(db, id, key, not db.items[id][key])
        save()
    end))
end

function Plugin:hold(row, list)
    local dialog
    local function entry(text, fn)
        return {{text=text, callback=function() UIManager:close(dialog); fn() end}}
    end
    local buttons = {
        entry(row.read and tr("Mark as unread") or tr("Mark as read"), function()
            self:toggle(row.id, "read"); list:refresh()
        end),
        entry(row.starred and tr("Remove from favorites") or tr("Add to favorites"), function()
            self:toggle(row.id, "starred"); list:refresh()
        end),
    }
    if http.secure(row.link) then
        buttons[#buttons+1] = entry(prefersFull(row) and tr("Feed text") or tr("Full text"),
            function() self:open(row, not prefersFull(row)) end)
    end
    dialog = ButtonDialog:new{title=headline(row), buttons=buttons}
    UIManager:show(dialog)
end

function Plugin:select(changes)
    view.feed, view.folder = changes.feed, changes.folder
    view.filter = changes.filter or view.filter
    view.ids, view.first = nil, 1
    self:show()
end

function Plugin:channels()
    local folders, feeds, total = {}, {}, 0
    local unread = {}
    for _, row in pairs(db.items) do
        if not row.read then unread[row.feed] = (unread[row.feed] or 0) + 1; total = total + 1 end
    end
    local function name(text, count) return count > 0 and text .. "  (" .. count .. ")" or text end
    local menu
    local function choose(changes) return function() UIManager:close(menu); self:select(changes) end end
    local counts = {}
    for id, title in pairs(db.feeds) do
        local count, folder = unread[id] or 0, (db.folders or {})[id]
        feeds[#feeds+1] = {text=name(title, count), callback=choose{feed=id}}
        if folder then counts[folder] = (counts[folder] or 0) + count end
    end
    for folder, count in pairs(counts) do
        folders[#folders+1] = {text=name("▸ " .. folder, count), callback=choose{folder=folder}}
    end
    local function order(a,b) return a.text:lower() < b.text:lower() end
    table.sort(folders, order)
    table.sort(feeds, order)
    local items = {{text=name(tr("All feeds"), total), callback=choose{}}}
    for _, group in ipairs({folders, feeds}) do
        for _, item in ipairs(group) do items[#items+1] = item end
    end
    menu = Menu:new{title=tr("Feeds"), item_table=items, is_popout=false, is_borderless=true}
    UIManager:show(menu)
end

function Plugin:markAll(list)
    UIManager:show(ConfirmBox:new{
        text=tr("Mark every article in this list as read?"), ok_text=tr("Mark them"),
        ok_callback=function()
            run(nil, function()
                for _, row in ipairs(list.rows) do sync.set(db, row.id, "read", true) end
                save()
            end)
            list:refresh()
        end,
    })
end

function Plugin:options(list)
    local dialog
    local function entry(text, fn)
        return {{text=text, callback=function() UIManager:close(dialog); fn() end}}
    end
    local function switch(text, key)
        return entry((db[key] and "☑ " or "☐ ") .. text, function()
            run(nil, function() db[key] = not db[key]; save() end)
        end)
    end
    dialog = ButtonDialog:new{buttons={
        entry(tr("Feeds and folders"), function() self:channels() end),
        entry(tr("Sync"), function() self:download() end),
        entry(tr("Mark all as read"), function() self:markAll(list) end),
        entry(tr("Excerpt lines: %d", db.lines or 2), function()
            run(nil, function() db.lines = ((db.lines or 2) + 1) % 5; save() end)
            list.lines = db.lines
            list:refresh()
        end),
        entry(tr("Photographs in the list"), function() self:choosePhotos(list) end),
        switch(tr("Mark as read when turning the page"), "scroll"),
        switch(tr("Download images when opening"), "images"),
        switch(tr("Open articles with the full text"), "fulltext"),
        entry((db.logo and "☑ " or "☐ ") .. tr("Feed logo in the articles"), function() self:toggleLogo() end),
        entry(tr("Language"), function() self:chooseLanguage(list) end),
    }}
    UIManager:show(dialog)
end

function Plugin:show()
    if not db.endpoint then return self:login() end
    if not view.ids then self:query() end
    local rows = {}
    for _, id in ipairs(view.ids) do rows[#rows+1] = db.items[id] end
    if self.list then UIManager:close(self.list) end
    local function tab(text, filter)
        return {text=text, selected=view.filter == filter, callback=function()
            self:select{filter=filter, feed=view.feed, folder=view.folder}
        end}
    end
    self.list = List:new{
        title=(view.feed and db.feeds[view.feed] or view.folder or "KO FreshInk") .. " ▾",
        tabs={tab(tr("All"), "all"), tab(tr("Unread"), "unread"), tab(tr("Favorites"), "starred"),
            {text=tr("Sync"), callback=function() self:download() end}},
        rows=rows, first=view.first, lines=db.lines or 2,
        photos=db.photos or 0,
        photo=function(row, width, height)
            if not row.photo then return end
            local ok, image = pcall(photo.load, cache(row.id) .. "-thumb.jpg", width, height)
            return ok and image or nil
        end,
        headline=headline,
        describe=describe,
        on_open=function(row) self:open(row) end,
        on_hold=function(row, list) self:hold(row, list) end,
        on_move=function(first) view.first = first end,
        on_pass=function(passed)
            if not db.scroll then return end
            return (run(nil, function()
                for _, row in ipairs(passed) do sync.set(db, row.id, "read", true) end
                save()
            end))
        end,
        on_title=function() self:channels() end,
        on_options=function(list) self:options(list) end,
        on_close=function() self.list = nil end,
    }
    UIManager:show(self.list, "full")
end

function Plugin:onKOFreshRSS()
    if self.article then self.ui:onHome() -- init() in the file browser shows the list again.
    else
        view.ids, view.first = nil, 1
        self:show()
    end
    return true
end

function Plugin:following()
    for i, id in ipairs(view.ids or {}) do
        if id == self.article then
            for next_index = i+1, #view.ids do
                if db.items[view.ids[next_index]] then return db.items[view.ids[next_index]] end
            end
        end
    end
end

-- Ways back that need no menu: the link at the top and the end of the text, the
-- top left corner of any page, and turning back from the first page.
function Plugin:returnGestures()
    local ui = self.ui
    local function leave()
        UIManager:nextTick(function() ui:onHome() end)
        return true
    end
    if ui.link then
        local follow = ui.link.onGotoLink
        ui.link.onGotoLink = function(this, link, ...)
            local action = type(link) == "table" and type(link.xpointer) == "string"
                and link.xpointer:match("^%a+:(%a+)$")
            if action == "back" then return leave() end
            if action == "full" or action == "feed" then
                UIManager:nextTick(function() self:open(db.items[self.article], action == "full") end)
                return true
            end
            if action == "star" then
                UIManager:nextTick(function() self:star() end)
                return true
            end
            if action == "unread" then
                run(nil, function() sync.set(db, self.article, "read", false); save() end)
                return leave()
            end
            return follow(this, link, ...)
        end
    end
    if ui.rolling then
        local turn = ui.rolling.onGotoViewRel
        ui.rolling.onGotoViewRel = function(this, diff, ...)
            local top = ui.view.view_mode == "scroll" and (this.current_pos or 0) <= 0
                or ui.view.view_mode == "page" and this.current_page == 1
            if diff < 0 and top then return leave() end
            return turn(this, diff, ...)
        end
    end
    ui:registerTouchZones({{
        id="kofreshrss_back", ges="tap",
        screen_zone={ratio_x=0, ratio_y=0, ratio_w=0.3, ratio_h=0.12},
        overrides={"tap_link", "readermenu_tap", "readermenu_ext_tap", "readerhighlight_tap",
            "tap_top_left_corner", "tap_forward", "tap_backward"},
        handler=leave,
    }})
end

-- Paging past the end of an article offers the next one instead of the book dialog.
function Plugin:onReaderReady()
    if not self.article then return end
    self:returnGestures()
    if not self.ui.status then return end
    self.ui.status.onEndOfBook = function()
        local row, dialog = db.items[self.article]
        local following = self:following()
        local function entry(text, fn, enabled)
            return {{text=text, enabled=enabled, callback=function()
                UIManager:close(dialog)
                UIManager:nextTick(fn)
            end}}
        end
        local buttons = {
            entry(tr("Next article"), function() self:open(following) end, following ~= nil),
            entry(tr("Back to the list"), function() self.ui:onHome() end),
            entry(row.starred and tr("Remove from favorites") or tr("Add to favorites"), function() self:star() end),
        }
        if http.secure(row.link) then
            local whole = self.ui.document.file:find("-full-", 1, true) ~= nil
            table.insert(buttons, 2, entry(whole and tr("Feed text") or tr("Full text"),
                function() self:open(row, not whole) end))
        end
        dialog = ButtonDialog:new{
            name="end_document", title=following and tr("Next: %s", headline(following)) or tr("This is the last article in the list."),
            buttons=buttons,
        }
        UIManager:show(dialog)
        return true
    end
end

function Plugin:addToMainMenu(menu_items)
    local function option(key, text)
        return {text=text, checked_func=function() return db[key] end, callback=function()
            run(nil, function() db[key] = not db[key]; save() end)
        end}
    end
    -- Built each time it opens, so that it follows the chosen language.
    menu_items.kofreshrss = {text="KO FreshInk", sorting_hint="tools", sub_item_table_func=function()
        local reading = self.article and db.items[self.article]
        local entries = {
            {text=reading and tr("Back to the list") or tr("Articles"), callback=function() self:onKOFreshRSS() end},
            {text=tr("Sync"), callback=function() self:download() end, separator=true},
            option("scroll", tr("Mark as read when turning the page")),
            option("images", tr("Download images when opening")),
            option("fulltext", tr("Open articles with the full text")),
            {text=tr("Feed logo in the articles"), checked_func=function() return db.logo end,
                callback=function() self:toggleLogo() end},
            {text=tr("Photographs in the list"), callback=function() self:choosePhotos() end},
            option("remember", tr("Save the session unencrypted")),
            {text=tr("Language"), callback=function() self:chooseLanguage() end},
            {text=tr("Connect to FreshRSS"), callback=function() self:login() end},
            {text=tr("Disconnect"), enabled_func=function() return db.endpoint ~= nil end, callback=function()
                UIManager:show(ConfirmBox:new{
                    text=tr("Remove the session, the index and the pending changes? HTML and EPUB files are kept."),
                    ok_callback=function()
                        run(nil, function()
                            db, token = {items={},feeds={},scroll=true,language=db.language}, nil
                            view = {filter="unread", first=1}
                            save()
                        end)
                    end,
                })
            end},
        }
        if reading then
            for key, text in pairs({read=tr("Read"), starred=tr("Favorite")}) do
                table.insert(entries, 2, {text=text, checked_func=function() return reading[key] end,
                    callback=function()
                        if key == "starred" then self:star() else self:toggle(reading.id, key) end
                    end})
            end
        end
        return entries
    end}
end

return Plugin
