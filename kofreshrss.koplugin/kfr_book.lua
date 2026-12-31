-- Generate a self-contained EPUB from the feed, never executing publisher HTML.
local Archiver = require("ffi/archiver")
local text = require("kfr_text")
local url = require("socket.url")
local http = require("kfr_http")
local tr = require("kfr_i18n")
local M = {}

local function escape(s)
    return (s:gsub("[%z\1-\8\11\12\14-\31]", ""):gsub("[&<>\"]", {
        ["&"]="&amp;", ["<"]="&lt;", [">"]="&gt;", ['"']="&quot;",
    }))
end

local function imageType(bytes)
    if bytes:sub(1,3) == "\255\216\255" then return "jpeg" end
    if bytes:sub(1,8) == "\137PNG\r\n\26\n" then return "png" end
    if bytes:sub(1,4) == "GIF8" then return "gif" end
end

local function attribute(tag, name)
    return tag:match("%s" .. name .. '%s*=%s*"([^"]+)"')
        or tag:match("%s" .. name .. "%s*=%s*'([^']+)'")
        or tag:match("%s" .. name .. "%s*=%s*([^%s>]+)")
end

-- Width and height in pixels from the file header, or nil.
local function pixels(kind, bytes)
    if kind == "png" and #bytes >= 24 then
        return bytes:byte(18) * 65536 + bytes:byte(19) * 256 + bytes:byte(20),
            bytes:byte(22) * 65536 + bytes:byte(23) * 256 + bytes:byte(24)
    elseif kind == "gif" and #bytes >= 10 then
        return bytes:byte(7) + bytes:byte(8) * 256, bytes:byte(9) + bytes:byte(10) * 256
    elseif kind == "jpeg" then
        local pos = 3
        while pos + 8 <= #bytes and bytes:byte(pos) == 255 do
            local marker = bytes:byte(pos + 1)
            -- Start of frame, except the three codes in that range with another meaning.
            if marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
                return bytes:byte(pos + 7) * 256 + bytes:byte(pos + 8), bytes:byte(pos + 5) * 256 + bytes:byte(pos + 6)
            end
            pos = pos + 2 + bytes:byte(pos + 2) * 256 + bytes:byte(pos + 3)
        end
    end
end

-- HTTPS address of an image tag, leaving out tracking pixels.
local function source(tag, base)
    local src = attribute(tag, "data%-src") or attribute(tag, "src")
    if not src or attribute(tag,"width") == "1" or attribute(tag,"height") == "1" then return end
    src = text.decode(src)
    if src:sub(1,2) == "//" then src = "https:" .. src
    elseif http.valid(base) then src = url.absolute(base, src) end
    return http.valid(src) and src or nil
end

function M.photo(html, base)
    for tag in html:gmatch("<[iI][mM][gG]%s[^>]*>") do
        local src = source(tag, base)
        if src then return src end
    end
end

-- Keep paragraphs and inline images in source order. Only local image names
-- are emitted in the EPUB. A failed image never prevents reading the text.
local function render(html, base, fetch)
    local blocks, words, images, seen = {}, {}, {}, {}
    local budget, attempts = 12*1024*1024, 0
    html = html:gsub("[\1-\4]", "")
    local bold, italic, wrap = false, false, "p"
    -- Markers 1-4 toggle bold and italics. Every run is closed on its own, so
    -- unbalanced publisher markup still produces valid XHTML.
    local function flush()
        local plain = text.decode(table.concat(words)):gsub("%s+", " ")
        local out = {}
        for marker, run in ("\0" .. plain):gmatch("([%z\1-\4])([^%z\1-\4]*)") do
            if marker == "\1" then bold = true elseif marker == "\2" then bold = false
            elseif marker == "\3" then italic = true elseif marker == "\4" then italic = false end
            if run ~= "" then
                run = escape(run)
                if italic then run = "<i>" .. run .. "</i>" end
                if bold then run = "<b>" .. run .. "</b>" end
                out[#out+1] = run
            end
        end
        if plain:gsub("[\1-\4]", ""):find("%S") then
            local line = table.concat(out)
            if wrap == "li" then line = "<p>• " .. line .. "</p>"
            elseif wrap == "blockquote" then line = "<blockquote><p>" .. line .. "</p></blockquote>"
            else line = "<" .. wrap .. ">" .. line .. "</" .. wrap .. ">" end
            blocks[#blocks+1] = line
        end
        words = {}
    end
    local inline = {b={"\1","\2"}, strong={"\1","\2"}, i={"\3","\4"}, em={"\3","\4"}}
    local quoted = false
    local function image(tag)
        if not fetch or attempts >= 8 or budget < 1 then return end
        local src = source(tag, base)
        if not src or seen[src] then return end
        attempts = attempts + 1
        seen[src] = true
        local ok, bytes = pcall(fetch, src, nil, nil, math.min(3*1024*1024, budget))
        local kind = ok and imageType(bytes)
        if not kind then return end
        budget = budget - #bytes
        local name = "image" .. (#images+1) .. "." .. kind
        images[#images+1] = {name=name, kind=kind, bytes=bytes}
        flush()
        -- Photographs fill the column, but square and tall ones are narrowed so that
        -- they fit below the headline. Small images keep their size.
        local width, height = pixels(kind, bytes)
        local class, size = "figure", ""
        if width and width >= 400 and height > 0 then
            class = "photo"
            size = string.format(' style="width: %d%%"', math.max(40, math.min(100, math.floor(70 * width / height))))
        end
        blocks[#blocks+1] = '<p class="' .. class .. '"><img src="' .. name .. '" alt=""' .. size .. '/></p>'
    end
    local skip, pos = nil, 1
    local sections = {p=true, br=true, div=true, blockquote=true, li=true, tr=true,
        h1=true, h2=true, h3=true, h4=true, h5=true, h6=true, figcaption=true}
    for start, tag, finish in html:gmatch("()(<[^>]*>)()") do
        if not skip then words[#words+1] = html:sub(pos, start-1) end
        pos = finish
        local closing, name = tag:lower():match("^<%s*(/?)([%w]+)")
        if skip then
            if closing == "/" and name == skip then skip = nil end
        elseif closing == "" and (name == "style" or name == "script" or name == "head" or name == "noscript") then
            skip = name
        elseif name == "img" then image(tag)
        elseif inline[name] then words[#words+1] = inline[name][closing == "/" and 2 or 1]
        elseif sections[name] then
            flush()
            if name == "blockquote" then quoted = closing == "" end
            if name ~= "br" then
                wrap = quoted and "blockquote" or "p"
                if closing == "" then
                    if name == "li" then wrap = "li" elseif name:match("^h%d$") then wrap = "h3" end
                end
            end
        end
    end
    if not skip then words[#words+1] = html:sub(pos) end
    flush()
    return table.concat(blocks, "\n"), images
end

-- KOReader indents paragraphs and may use no side margins at all.
local style = [[
body { padding: 0 1.1em; }
h1 { font-size: 1.4em; line-height: 1.2; text-align: left; margin: 0.3em 0 0.4em; hyphens: none; }
h3 { font-size: 1.1em; text-align: left; margin: 0.9em 0 0.3em; }
p { text-indent: 0; margin: 0 0 0.6em; }
blockquote { margin: 0.3em 1em 0.8em; font-style: italic; }
table { width: 100%; border: none; margin: 0; padding: 0; }
td { border: none; margin: 0; padding: 0; vertical-align: middle; text-align: left; }
.back { font-size: 0.8em; }
.back a, .tools a { text-decoration: none; color: black; }
.tools { text-align: right; white-space: nowrap; }
.tools img { width: 2.2em; height: 2.2em; }
.source { font-size: 0.85em; }
.logo { width: 2em; text-align: right; }
.logo img { width: 1.7em; height: 1.7em; }
.logo span { background-color: black; color: white; font-weight: bold; padding: 0.1em 0.45em; }
.photo, .figure { text-align: center; margin: 0.5em 0 0.9em; }
.photo img { height: auto; }
.figure img { max-width: 100%; }
.switch { text-align: center; margin: 1.4em 0 0.6em; }
.switch a { text-decoration: none; color: black; font-weight: bold; border: 1px solid black; padding: 0.4em 1.2em; }
.end { text-align: left; margin-top: 1.2em; }
]]

-- main.lua handles these addresses.
M.back, M.full, M.feed = "kofreshrss:back", "kofreshrss:full", "kofreshrss:feed"
M.star, M.unread = "kofreshrss:star", "kofreshrss:unread"

-- The icons of FreshInk, with room around them because the link is as large as the image.
local function icon(shapes)
    return '<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36" viewBox="-6 -6 36 36">'
        .. '<g fill="none" stroke="#000" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">'
        .. shapes .. '</g></svg>'
end
local sheet = "M7 3h10a2 2 0 0 1 2 2v14a2 2 0 0 1 -2 2h-10a2 2 0 0 1 -2 -2v-14a2 2 0 0 1 2 -2z"
local star = "M12 3l2.8 5.8 6.3 0.9 -4.6 4.4 1.1 6.3 -5.6 -3 -5.6 3 1.1 -6.3 -4.6 -4.4 6.3 -0.9z"
local icons = {
    ["full.svg"]=icon('<path d="' .. sheet .. 'M8.5 8h7M8.5 12h7M8.5 16h4"/>'),
    ["feed.svg"]=icon('<path fill="#000" d="' .. sheet .. '"/><path stroke="#fff" d="M8.5 8h7M8.5 12h7M8.5 16h4"/>'),
    ["original.svg"]=icon('<path d="M10 5h-3a2 2 0 0 0 -2 2v10a2 2 0 0 0 2 2h10a2 2 0 0 0 2 -2v-3M14.5 4h5.5v5.5M20 4l-9 9"/>'),
    ["star.svg"]=icon('<path d="' .. star .. '"/>'),
    ["starred.svg"]=icon('<path fill="#000" d="' .. star .. '"/>'),
    ["unread.svg"]=icon('<path d="M5 5h14a2 2 0 0 1 2 2v10a2 2 0 0 1 -2 2h-14a2 2 0 0 1 -2 -2v-10a2 2 0 0 1 2 -2z'
        .. 'M3.5 7.5l8.5 6 8.5 -6"/>'),
}

-- head.source is the line with the feed and the date. With head.logo the feed has a
-- picture beside it: head.picture, a PNG, or else its first letter.
local function page(row, feed, full, head, content)
    local title = escape(text.plain(row.title))
    if title == "" then title = escape(feed) end
    local back = '<a href="' .. M.back .. '">‹ ' .. tr("Back to the list") .. '</a>'
    local tools = {}
    local function tool(address, name, label)
        tools[#tools+1] = '<a href="' .. address .. '"><img src="' .. name .. '.svg" alt="' .. escape(label) .. '"/></a>'
    end
    local whole = full and M.feed or M.full
    local label = full and tr("Feed text") or tr("Full text")
    local switch, original = "", ""
    if http.secure(row.link) then
        tool(whole, full and "feed" or "full", label)
        switch = '<p class="switch"><a href="' .. whole .. '">' .. label .. '</a></p>'
    end
    if http.valid(row.link) then
        tool(escape(row.link), "original", "Original")
        original = '  ·  <a href="' .. escape(row.link) .. '">Original</a>'
    end
    tool(M.star, row.starred and "starred" or "star",
        row.starred and tr("Remove from favorites") or tr("Add to favorites"))
    tool(M.unread, "unread", tr("Mark as unread"))
    local logo = ""
    if head.logo then
        local first = text.plain(feed):match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
        logo = '<td class="logo">' .. (head.picture and '<img src="logo.png" alt=""/>'
            or '<span>' .. escape(first:upper()) .. '</span>') .. '</td>'
    end
    return table.concat({[[<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>]], title, [[</title>
<link rel="stylesheet" type="text/css" href="style.css"/></head>
<body><table><tr><td class="back">]], back, '</td><td class="tools">', table.concat(tools), [[</td></tr></table>
<table><tr><td class="source">]], escape(head.source or feed), '</td>', logo, [[</tr></table>
<h1>]], title, '</h1><!--text-->', content, '<!--end-->', switch, '<p class="end">', back, original, '</p></body></html>'})
end

-- Replace the file only once it is complete.
local function pack(path, files)
    local archive = Archiver.Writer:new{}
    local tmp = path .. ".tmp"
    assert(archive:open(tmp, "epub"))
    local ok, err = pcall(function()
        for i, file in ipairs(files) do
            -- The first entry is the type of the file, which goes uncompressed.
            if i < 3 then assert(archive:setZipCompression(i == 1 and "store" or "deflate")) end
            assert(archive:addFileFromMemory(file[1], file[2], os.time()))
        end
    end)
    archive:close()
    if not ok then os.remove(tmp); error(err) end
    assert(os.rename(tmp, path))
end

-- With full, html is the text of the page instead of the one in the feed.
function M.create(path, row, feed, html, fetch, full, head)
    head = head or {}
    local content, images = render(html, row.link, fetch)
    if content == "" then content = "<p>" .. tr("The feed did not include the text of this article.") .. "</p>" end
    local title = escape(text.plain(row.title))
    if title == "" then title = escape(feed) end
    local uid = "urn:kofreshrss:" .. row.id
    local files = {{"mimetype", "application/epub+zip"}}
    local function add(name, bytes) files[#files+1] = {name, bytes} end
    add("META-INF/container.xml", [[<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
<rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>]])
    local manifest = {}
    for i, img in ipairs(images) do
        add(img.name, img.bytes)
        manifest[i] = string.format('<item id="pic%d" href="%s" media-type="image/%s"/>', i, img.name, img.kind)
    end
    for name, bytes in pairs(icons) do
        add(name, bytes)
        manifest[#manifest+1] = string.format('<item id="%s" href="%s" media-type="image/svg+xml"/>', name:match("%a+"), name)
    end
    add("book.opf", string.format([[<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="uid">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="uid">%s</dc:identifier><dc:title>%s</dc:title><dc:creator>%s</dc:creator><dc:language>und</dc:language>
</metadata><manifest><item id="article" href="article.xhtml" media-type="application/xhtml+xml"/>
<item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
<item id="style" href="style.css" media-type="text/css"/>%s</manifest>
<spine toc="toc"><itemref idref="article"/></spine></package>]], uid, title, escape(feed), table.concat(manifest)))
    add("toc.ncx", string.format([[<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><head>
<meta name="dtb:uid" content="%s"/><meta name="dtb:depth" content="1"/>
<meta name="dtb:totalPageCount" content="0"/><meta name="dtb:maxPageNumber" content="0"/></head>
<docTitle><text>%s</text></docTitle><navMap><navPoint id="start" playOrder="1">
<navLabel><text>%s</text></navLabel><content src="article.xhtml"/></navPoint></navMap></ncx>]], uid, title, title))
    add("style.css", style)
    if head.picture then add("logo.png", head.picture) end
    add("article.xhtml", page(row, feed, full, head, content))
    pack(path, files)
    return #images
end

-- Bring what surrounds the text up to date, such as the star, without asking for the images again.
function M.update(path, row, feed, full, head)
    local archive = Archiver.Reader:new()
    assert(archive:open(path))
    local files, names, old = {}, {}, nil
    for entry in archive:iterate() do names[#names+1] = entry.path end
    for _, name in ipairs(names) do
        local bytes = assert(archive:extractToMemory(name))
        if name == "article.xhtml" then old = bytes
        elseif name ~= "logo.png" then files[#files+1] = {name, bytes} end
    end
    archive:close()
    local new = page(row, feed, full, head, assert(old:match("<!%-%-text%-%->(.*)<!%-%-end%-%->")))
    if new == old then return end
    if head.picture then files[#files+1] = {"logo.png", head.picture} end
    files[#files+1] = {"article.xhtml", new}
    pack(path, files)
end

return M
