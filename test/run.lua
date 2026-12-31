-- Run from KOReader/ with: luajit test/run.lua
-- The simulated server answers with Lua tables, so no JSON library is needed.
package.path = "kofreshrss.koplugin/?.lua;" .. package.path
package.preload["rapidjson"] = function() return {decode=function(value) return value end} end
local entities = {amp="&", lt="<", gt=">", quot='"', nbsp=" "}
package.preload["util"] = function()
    return {
        htmlEntitiesToUtf8=function(s) return (s:gsub("&(%a+);", entities)) end,
    }
end
package.preload["kfr_http"] = function()
    local function valid(s) return s:match("^https://") ~= nil end
    return {valid=valid, secure=function(s) s = s:gsub("^http://", "https://"); return valid(s) and s or nil end}
end
package.preload["socket.url"] = function() return {absolute=function(base, s) return s:match("^%a+:") and s or base .. s end} end
local archive
package.preload["ffi/archiver"] = function()
    return {Writer={new=function()
        archive = {}
        return {open=function(_, path) archive.path = path; return assert(io.open(path, "wb")):close() end,
            close=function() end, setZipCompression=function() return true end,
            addFileFromMemory=function(_, name, bytes) archive[name] = bytes; return true end}
    end}, Reader={new=function()
        local kept = archive
        return {open=function() return true end, close=function() end,
            extractToMemory=function(_, name) return kept[name] end,
            iterate=function()
                local name
                return function()
                    repeat name = next(kept, name) until name ~= "path"
                    return name and {path=name}
                end
            end}
    end}}
end

local sync, book = require("kfr_sync"), require("kfr_book")
local function equal(actual, expected, what)
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(what, tostring(expected), tostring(actual)), 2)
    end
end

-- Server with a read recent story (1), an unread one (2) and a starred one whose id needs 64 bits.
local big = "18446744073709551615"
local server = {read={["1"]=true}, starred={[big]=true}, recent={"2", "1"}, edits={}}
local function request(address, token, form)
    if address:find("/accounts/ClientLogin", 1, true) then
        equal(form, "Email=x&Passwd=a%26b", "login form")
        return "SID=1\nAuth=x/abc\n"
    end
    equal(token, "x/abc", "token")
    if address:find("subscription/list", 1, true) then
        return {subscriptions={{id="feed/1", title="Diari", categories={{label="Món"}}}}}
    elseif address:match("/token$") then return "csrf\n"
    elseif address:match("/edit%-tag$") then
        if server.offline then error("offline", 0) end
        server.edits[#server.edits+1] = form
        local add, key = form:match("&([ar])=user%%2F%-%%2Fstate%%2Fcom%.google%%2F(%a+)")
        for id in form:gmatch("&i=(%d+)") do server[key][id] = add == "a" or nil end
        return "OK"
    elseif address:find("stream/items/ids", 1, true) then
        local refs = {}
        if address:find("starred", 1, true) then
            for id in pairs(server.starred) do refs[#refs+1] = {id=id} end
        else
            for _, id in ipairs(server.recent) do
                if not address:find("&xt=", 1, true) or not server.read[id] then refs[#refs+1] = {id=id} end
            end
        end
        return {itemRefs=refs}
    end
    local items = {}
    for id in form:gmatch("i=(%d+)") do
        local hex = id == big and "ffffffffffffffff" or ("%016x"):format(tonumber(id))
        items[#items+1] = {id="tag:google.com,2005:reader/item/" .. hex, title="T" .. id, published=100,
            origin={streamId="feed/1"}, summary={content="<p>Text</p>"}, alternate={{href="https://e.org/"}}}
    end
    return {items=items}
end

local db = {endpoint="https://e.org/api/greader.php", items={}, feeds={}}
local forgotten = {}
local function run()
    return sync.sync(db, request, "x/abc", function() end, function() return "Text" end, nil,
        function(id) forgotten[id] = true end)
end
equal(sync.login(request, db.endpoint, "x", "a&b"), "x/abc", "login")
equal(run(), 3, "first sync")
equal(db.folders["feed/1"], "Món", "folder")
equal(db.items["2"].excerpt, "Text", "excerpt")
equal(db.items["1"].read, true, "read on server")
equal(db.items["2"].read, false, "unread on server")
equal(db.items[big].starred, true, "64-bit id")

server.offline = true
sync.set(db, "2", "read", true)
equal(pcall(run), false, "offline sync")
equal(db.items["2"].pending_read, true, "queued change")
server.offline = nil
equal(run(), 0, "second sync")
equal(server.read["2"], true, "uploaded change")
equal(db.items["2"].pending_read, nil, "acknowledged change")
server.read["2"] = nil
run()
equal(db.items["2"].read, false, "change made elsewhere")
server.recent = {"2"}
run()
equal(db.items["1"], nil, "old read story")
equal(forgotten["1"] and not forgotten["2"], true, "forgotten files")

local plain = require("kfr_text").plain
equal(plain("<p>Espa&ntilde;a &eacute;s</p><p>m&aacute;s <b>gran</b>&hellip; &Agrave;&yuml;&iexcl;</p>"), "España és más gran… Àÿ¡", "entities")
equal(plain("A &amp;eacute; B<br/>C<style>x</style>"), "A &eacute; B C", "escaped entity")

local path = os.tmpname()
local row = {id="1", title="A &amp; B", link="https://e.org/"}
local images = book.create(path, row, "Diari", [[<h2>Títol</h2><p>Un <b>mot <i>clau</b> &lt;x&gt;</i></p>
<script>alert(1)</script><ul><li>Punt</li></ul><blockquote><p>Cita</p></blockquote><p>Fi<br>nal</p><img src="/a.png">]],
    function(address) equal(address, "https://e.org//a.png", "image"); return "\137PNG\r\n\26\n" end)
os.remove(path)
os.remove(path .. ".tmp")
equal(images, 1, "images")
equal(book.photo([[<img width="1" src="/p.gif"><img src="http://x/"><IMG data-src='/b.jpg' src="/a">]], "https://e.org/"),
    "https://e.org//b.jpg", "list photograph")
equal(book.photo("<p>Text</p>", "https://e.org/"), nil, "no photograph")
local text = archive["article.xhtml"]
for _, expected in ipairs({"<h3>Títol</h3>", "<p>Un <b>mot </b><b><i>clau</i></b><i> &lt;x&gt;</i></p>", "<p>• Punt</p>",
    "<blockquote><p>Cita</p></blockquote>", "<p>Fi</p>", "<p>nal</p>", 'class="figure"><img src="image1.png"', 'href="kofreshrss:back"'}) do
    if not text:find(expected, 1, true) then error("Missing " .. expected .. " in\n" .. text) end
end
equal(text:find("alert", 1, true), nil, "scripts")
equal(text:match('href="kofreshrss:(%a+)">Full text<'), "full", "button for the full text")
book.create(path, row, "Diari", "<p>Text</p>", nil, true)
os.remove(path)
os.remove(path .. ".tmp")
equal(archive["article.xhtml"]:match('href="kofreshrss:(%a+)">Feed text<'), "feed", "button for the feed text")

-- The feed and the date go above the title. An update changes only what surrounds the text.
local function order(s, ...)
    local last = 0
    for _, word in ipairs({...}) do
        last = s:find(word, last + 1, true) or error("Missing or out of place: " .. word .. " in\n" .. s)
    end
end
local line = "Diari  ·  31/12/26"
row.starred = false
book.create(path, row, "Diari", "<p>100% text</p>", nil, false, {source=line})
order(archive["article.xhtml"], "kofreshrss:back", 'kofreshrss:full"><img', 'https://e.org/"><img', 'kofreshrss:star"><img src="star.svg',
    'kofreshrss:unread"><img', line, "<h1>A &amp; B</h1>", "100% text", ">Full text<")
equal(archive["article.xhtml"]:find('class="logo"', 1, true), nil, "logo turned off")
local before = archive
book.update(path, row, "Diari", false, {source=line})
equal(archive, before, "nothing to update")
row.starred = true
book.update(path, row, "Diari", false, {source=line, logo=true, picture="PNG"})
order(archive["article.xhtml"], 'src="starred.svg"', line, 'src="logo.png"', "<h1>", "100% text")
equal(archive["logo.png"] .. archive["mimetype"], "PNGapplication/epub+zip", "updated files")
for name in pairs(before) do equal(archive[name] ~= nil, true, "kept " .. name) end
book.update(path, row, "Època", false, {logo=true})
order(archive["article.xhtml"], "<span>È", "<h1>")
equal(archive["logo.png"], nil, "logo without a picture")
os.remove(path)

-- Favicons of 2 x 2 pixels: transparency, a palette with a mask, a PNG inside and broken files.
package.preload["ui/renderimage"] = function() return {} end
local favicon = require("kfr_photo").unpack
local function le(n, size)
    local out = ""
    for _ = 1, size do out = out .. string.char(n % 256); n = math.floor(n / 256) end
    return out
end
local function ico(data) return "\0\0\1\0\1\0\2\2\0\0\1\0\32\0" .. le(#data, 4) .. le(22, 4) .. data end
local function dib(depth, data)
    return le(40, 4) .. le(2, 4) .. le(4, 4) .. le(1, 2) .. le(depth, 2) .. ("\0"):rep(24) .. data
end
local white = "\255\255\255"
equal(favicon(ico(dib(32, "\1\2\3\255\9\9\9\0\0\0\0\255\0\0\0\255" .. ("\0"):rep(8)))):sub(55),
    "\1\2\3" .. white .. "\0\0" .. "\0\0\0\0\0\0\0\0", "transparent favicon")
equal(favicon(ico(dib(1, "\5\6\7\0\8\9\10\0" .. "\64\0\0\0\128\0\0\0" .. "\0\0\0\0\64\0\0\0"))):sub(55),
    "\5\6\7\8\9\10\0\0" .. "\8\9\10" .. white .. "\0\0", "favicon with a palette")
equal(favicon(ico("\137PNG rest")), "\137PNG rest", "PNG favicon")
equal(favicon("\137PNG rest"), "\137PNG rest", "other images")
for cut = 4, 80 do favicon(ico(dib(8, ("x"):rep(9))):sub(1, cut)) end
equal(favicon(ico(dib(32, "short"))), nil, "broken favicon")

-- The same pages as FullTextTest.java in FreshInk.
local extract = require("kfr_full").extract
local long = ("A sentence of the article that is long enough to count, with a comma. "):rep(4)
local function count(s, what) return select(2, s:gsub(what, "")) end
local function has(html, expected, missing)
    for _, word in ipairs(expected) do if not html:find(word, 1, true) then error("Missing " .. word .. " in\n" .. html) end end
    for _, word in ipairs(missing) do if html:find(word, 1, true) then error("Unexpected " .. word .. " in\n" .. html) end end
end
local site = "https://example.org"
local html = extract("<head><title>x</title><meta property='og:image' content='https://example.org/hero-1200x675.jpg'></head><body class='has-sidebar'>" ..
    "<nav><p>" .. long .. "MENU</p></nav><article><h1>Title</h1><div class='text'><p>First " .. long .. "</p>" ..
    "<h2>Part</h2><div class='newsletter-box'><p>Subscribe to our newsletter today, it is free of charge</p></div>" ..
    "<p>Second <a href='/more'>link</a>, " .. long .. "</p><img data-src='/late.jpg' src='data:image/gif;base64,AA'>" ..
    "<img src='/pixel.gif' width='1'><script>if (a < b) alert('</p>')</script><!-- <p>HIDDEN</p> -->" ..
    "<p title='a > b' onclick='x()'>Third &amp; last, " .. long .. "</p></div></article>" ..
    "<div class='comments'><p>COMMENT " .. long .. "</p></div><footer><p>" .. long .. "</p></footer></body>", site)
equal(html:sub(1, 47), '<img src="https://example.org/hero-1200x675.jpg', "lead image")
has(html, {"First", "<h2>Part</h2>", "Second link, ", "Third &amp; last", "https://example.org/late.jpg"},
    {"MENU", "Title", "newsletter", "pixel", "alert", "onclick", "COMMENT", "HIDDEN", "a > b"})
has(extract("<div id='main'><div><p>One " .. long .. "</p></div><div class='ad'><p>" .. long .. "BUY</p></div><div><p>Two " .. long ..
    "</p></div><div><div><p>Three " .. long .. "</p></div></div></div>", site), {"One", "Two", "Three"}, {"BUY"})
equal(count(extract("<meta property='og:image' content='https://example.org/a-1200x675.jpg'><article><p>" .. long ..
    "</p><img src='/a-600x300.jpg'><p>" .. long .. "</p></article>", site), "<img"), 1, "repeated lead image")
has(extract("<article><p>One " .. long .. "<p>Two " .. long .. "<ul><li>Dot<li>Dash</ul></article>", site),
    {"</p><p>Two", "<li>Dot</li><li>Dash</li>"}, {})
equal(extract("<div id='app'></div><p>Turn on JavaScript to read this page, please.</p>", site), nil, "page without an article")
equal(extract("", site), nil, "empty page")
for _, broken in ipairs({"<", "<p", "<p class=", "<p class='", "<!--", "</", "<script>", "</p></div><b></i>"}) do
    equal(extract(broken, site), nil, "broken page " .. broken)
end
has(extract("<meta charset='iso-8859-1'><p>Can\231\243 \150 " .. long .. "</p>", site), {"Cançó – "}, {})
has(extract("<p>Can\231\243 " .. long .. "</p>", site, "windows-1252"), {"Cançó"}, {})
equal(extract("<p>\207\240\232 " .. long .. "</p>", site, "windows-1251"), nil, "other alphabets")

local original = require("kfr_full").original
local story = "https://site.example/story/1"
equal(original('<p>Summary</p><p>&#187;&nbsp;<a href="http://site.example/go?a=1&amp;id=1" >noticia original</a> (example.org)</p>', story),
    "https://site.example/go?a=1&id=1", "link to the original")
equal(original("<a href='https://site.example/u'>/u/me</a> <span><a href='https://example.org/a'>[link]</a></span>", story),
    "https://example.org/a", "link of a forum")
for _, none in ipairs({"", "<p>original</p>", "<a href='" .. story .. "'>Original</a>", "<a href='javascript:x()'>original</a>", "<a>original</a>",
    "<a href='https://example.org/a'>A long headline about the originality of the work of others</a>", "<a href='https://example.org/a'>source</a>"}) do
    equal(original(none, story), nil, "no original in " .. none)
end

local function sized(width, height)
    local function word(n) return string.char(0, 0, math.floor(n / 256), n % 256) end
    book.create(path, row, "Diari", '<img src="/a.png">', function()
        return "\137PNG\r\n\26\n" .. word(13) .. "IHDR" .. word(width) .. word(height)
    end)
    os.remove(path)
    os.remove(path .. ".tmp")
    return archive["article.xhtml"]:match('width: (%d+)%%')
end
equal(sized(1000, 562), "100", "wide photograph")
equal(sized(1000, 1000), "70", "square photograph")
equal(sized(600, 1200), "40", "tall photograph")
equal(sized(200, 100), nil, "small image")

-- Only the API may go without HTTPS, and a server with HTTPS always has its certificate checked.
local sent, answers
package.preload["socket.http"] = function() return {request=function(r)
    sent = r
    local answer = answers and answers[r.url]
    r.sink("ok")
    return 1, answer and answer[1] or 200, answer and answer[2] or {}
end} end
package.preload["ssl.https"] = function() return {tcp=function(options) return function() return options end end} end
package.preload["ltn12"] = function() return {source={string=function(s) return s end}} end
package.preload["socketutil"] = function() return {set_timeout=function() end} end
package.loaded["socket.url"] = {parse=function(s)
    local scheme, host = s:match("^(%a+)://([^/:]+)")
    return {scheme=scheme, host=host, fragment=s:match("#(.*)")}
end, absolute=function(base, s) return s:match("^%a+://") and s or base:match("^%a+://[^/]+") .. s end}
local web = dofile("kofreshrss.koplugin/kfr_http.lua")
equal(web.request("http://nas:8080/api", "session"), "ok", "API without HTTPS")
equal(sent.create, nil, "plain connection")
equal(web.request("http://nas/accounts/ClientLogin", nil, "Email=a"), "ok", "login without HTTPS")
equal(web.request("https://e.org/api", "session"), "ok", "API with HTTPS")
equal(sent.create and sent.create().verify, "peer", "certificate check")
sent = nil
equal(pcall(web.request, "http://e.org/photo.jpg"), false, "photograph without HTTPS")
equal(pcall(web.request, "ftp://nas/api", "session"), false, "other schemes")
equal(sent, nil, "nothing sent")

equal(web.secure("http://e.org/a#b"), "https://e.org/a", "page address")
equal(web.secure("ftp://e.org/a"), nil, "page without a web address")
answers = {["https://e.org/a"]={301, {location="http://www.e.org/b#c"}}, ["https://www.e.org/b"]={302, {location="/d"}},
    ["https://www.e.org/d"]={200, {["content-type"]='text/html; charset="ISO-8859-1"'}},
    ["https://e.org/loop"]={302, {location="/loop"}}, ["https://e.org/no"]={403, {}}}
local _, final, charset = web.page("https://e.org/a")
equal(final .. " " .. charset, "https://www.e.org/d ISO-8859-1", "redirected page")
equal(sent.create and sent.headers.authorization, nil, "page without the session")
equal(pcall(web.page, "https://e.org/loop"), false, "endless redirection")
local _, blocked = pcall(web.page, "https://e.org/no")
equal(blocked:match("HTTP %d+$"), "HTTP 403", "blocked page")
equal(blocked:find("password", 1, true), nil, "message of a blocked page")

-- Every text in the code has a translation with the same placeholders, and none is left over.
local tr = require("kfr_i18n")
local used = {}
for _, name in ipairs({"main", "kfr_list", "kfr_book", "kfr_sync", "kfr_http"}) do
    local file = assert(io.open("kofreshrss.koplugin/" .. name .. ".lua"))
    for key in file:read("*a"):gmatch('tr%("(.-)"[,)]') do
        used[key] = true
        if not tr.texts[key] then error("No translation: " .. key) end
    end
    file:close()
end
local function placeholders(s) return (s:gsub("[^%%]*(%%?%a?)[^%%]*", "%1")) end
for key, translations in pairs(tr.texts) do
    equal(used[key], true, "unused text " .. key)
    equal(#translations, 2, "languages of " .. key)
    for _, text in ipairs(translations) do equal(placeholders(text), placeholders(key), "placeholders of " .. key) end
end
local system = "es_ES"
G_reader_settings = {readSetting=function() return system end}
equal(tr("Sync"), "Sincronizar", "language of KOReader")
system = "fr"
equal(tr("Sync"), "Sync", "other languages")
tr.choice = "ca"
equal(tr("Next: %s", "100%"), "Següent: 100%", "chosen language")
equal(dofile("kofreshrss.koplugin/_meta.lua").version:match("^%d+%.%d+%.%d+$") ~= nil, true, "version")
print("OK")
