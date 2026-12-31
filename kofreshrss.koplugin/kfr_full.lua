-- Finds the article inside a web page, for feeds that only send a summary.
-- It follows the same steps as FullText.java in FreshInk, the Android app.
local text = require("kfr_text")
local url = require("socket.url")
local http = require("kfr_http")
local M = {}

local shortest = 250

local function set(names)
    local result = {}
    for name in names:gmatch("%S+") do result[name] = true end
    return result
end

local void = set("img br hr input meta link source wbr area base col embed param track")
-- Their content is not HTML, or is not for reading.
local raw = set("script style textarea title iframe noscript template svg object")
local dropped = set("nav footer aside form button select dialog")
local blocks = set([[address article aside blockquote body center details div dl fieldset figcaption figure footer
    form h1 h2 h3 h4 h5 h6 header hr li main nav ol p pre section table ul]])
-- A paragraph or list item left open does not reach outside these.
local walls = set("article aside blockquote body div figure footer form header main nav section table td th ul ol")
local lists, tables = set("ul ol"), set("table")
local boxes, groups = set("div section ul ol p header table"), set("ul ol div section p")
local kept = set("p br div blockquote li tr h2 h3 h4 h5 h6 b strong i em")
local attributes = set([[class id href src data-src data-lazy-src data-original srcset data-srcset width height
    hidden aria-hidden role property content]])
local extra = set([[comment comments disqus related recommend recommended recommendation recommendations share sharing
    social newsletter subscribe promo advert advertisement ad ads sidebar cookie cookies breadcrumb breadcrumbs outbrain
    taboola popup modal toolbar pagination readmore mostread trending]])

-- Browsers read Latin-1 pages as Windows-1252.
local windows = {[128]="€", [130]="‚", [131]="ƒ", [132]="„", [133]="…", [134]="†", [135]="‡", [136]="ˆ", [137]="‰",
    [138]="Š", [139]="‹", [140]="Œ", [142]="Ž", [145]="‘", [146]="’", [147]="“", [148]="”", [149]="•", [150]="–",
    [151]="—", [152]="˜", [153]="™", [154]="š", [155]="›", [156]="œ", [158]="ž", [159]="Ÿ"}

-- The page in UTF-8, or nil when it uses another alphabet.
local function decoded(page, charset)
    charset = (charset or page:sub(1, 4096):match("[cC][hH][aA][rR][sS][eE][tT]%s*=%s*[\"']?([%w_-]+)") or ""):lower()
    if charset:find("^utf%-?8$") then return page end
    local rest = page:gsub("[%z\1-\127]+", ""):gsub("[\194-\223][\128-\191]", "")
        :gsub("[\224-\239][\128-\191][\128-\191]", ""):gsub("[\240-\244][\128-\191][\128-\191][\128-\191]", "")
    if rest == "" then return page end
    if charset ~= "" and not (charset:find("8859%-15?$") or charset:find("1252") or charset:find("latin")
        or charset:find("ascii")) then return end
    return (page:gsub("[\128-\255]", function(char)
        local code = char:byte()
        return windows[code] or string.char(192 + math.floor(code / 64), 128 + code % 64)
    end))
end

-- Reads the attributes that start at pos. Values may hold the character that ends the tag.
local function tag(page, pos)
    local attr = {}
    while true do
        pos = page:find("[^%s/]", pos)
        if not pos then return attr, #page + 1 end
        if page:byte(pos) == 62 then return attr, pos + 1 end
        local name, after = page:match("^([^%s=>/]+)%s*()", pos)
        if not name then name, after = "", pos + 1 end
        local value = ""
        if page:byte(after) == 61 then
            after = page:find("%S", after + 1) or #page + 1
            local quote = page:sub(after, after)
            if quote == '"' or quote == "'" then
                local close = page:find(quote, after + 1, true) or #page + 1
                value, after = page:sub(after + 1, close - 1), close + 1
            else
                value, after = page:match("^([^%s>]*)()", after)
            end
        end
        name = name:lower()
        if attributes[name] and not attr[name] then attr[name] = text.decode(value) end
        pos = after
    end
end

-- A tree of {name, attr, parent, children}, where the children can be texts, and the address of the lead image.
local function parse(page)
    local lower = page:lower()
    local body = {name="body", attr={}}
    local node, lead, pos = body, nil, 1
    local function write(piece)
        if piece ~= "" then node[#node+1] = piece:find("&", 1, true) and text.decode(piece) or piece end
    end
    -- Closes the nearest open element with that name, without going through the ones in stops.
    local function close(name, stops)
        local open = node
        while open ~= body do
            if open.name == name then node = open.parent; return end
            if stops and stops[open.name] then return end
            open = open.parent
        end
    end
    while true do
        local start = page:find("<", pos, true)
        if not start then write(page:sub(pos)); break end
        local slash, name, after = lower:match("^<(/?)(%a[%w:-]*)()", start)
        if name then
            write(page:sub(pos, start - 1))
            local attr
            attr, pos = tag(page, after)
            if name == "body" then body.attr = attr
            elseif name == "html" or name == "head" then -- Their content goes on in the same place.
            elseif slash == "/" then
                if name == "p" or name == "li" then close(name, walls)
                elseif blocks[name] then close(name)
                else close(name, blocks) end
            elseif raw[name] then
                local stop = lower:find("</" .. name, pos, true)
                pos = (stop and page:find(">", stop, true) or #page) + 1
            elseif name == "meta" then
                if attr.property == "og:image" then lead = lead or attr.content end
            else
                if blocks[name] then close("p", walls) end
                if name == "li" then close(name, lists)
                elseif name == "td" or name == "th" then close("td", tables); close("th", tables)
                elseif name == "tr" then close(name, tables) end
                local child = {name=name, attr=attr, parent=node}
                node[#node+1] = child
                if not void[name] then node = child end
            end
        elseif lower:find("^<[!?/]", start) then
            write(page:sub(pos, start - 1))
            local comment = page:sub(start, start + 3) == "<!--"
            local _, finish = page:find(comment and "-->" or ">", start + 2, true)
            pos = (finish or #page) + 1
        else
            write(page:sub(pos, start))
            pos = start + 1
        end
    end
    return body, lead
end

local function each(node, fn)
    for _, child in ipairs(node) do
        if type(child) == "table" then fn(child); each(child, fn) end
    end
end

-- Removes the elements inside node for which fn is true.
local function remove(node, fn)
    local count = 0
    for i = 1, #node do
        local child = node[i]
        node[i] = nil
        if type(child) ~= "table" or not fn(child) then
            count = count + 1
            node[count] = child
            if type(child) == "table" then remove(child, fn) end
        end
    end
end

local function linked(node) return node.length == 0 and 0 or node.links / node.length end
local function prose(node) return node.length >= 40 and linked(node) < 0.5 end

-- Counts the characters of each element, those inside links and those of prose.
local function measure(node)
    local length, links, paragraphs, anchors, images = 0, 0, 0, 0, node.name == "img" and 1 or 0
    for _, child in ipairs(node) do
        if type(child) == "string" then
            if child:find("%S") then
                local _, count = child:gsub("%s+", " "):gsub("[^\128-\191]", "")
                length = length + count
            end
        else
            measure(child)
            length, links, paragraphs = length + child.length, links + child.links, paragraphs + child.paragraphs
            anchors, images = anchors + child.anchors, images + child.images
        end
    end
    if node.name == "a" then links, anchors = length, anchors + 1 end
    node.length, node.links, node.anchors, node.images = length, links, anchors, images
    if (node.name == "p" or node.name == "pre" or node.name == "li") and prose(node) then paragraphs = paragraphs + length end
    node.paragraphs = paragraphs
end

local function named(node)
    local last = ""
    for word in ((node.attr.class or "") .. " " .. (node.attr.id or "")):lower():gmatch("[^%s_-]+") do
        if extra[word] or last == "read" and word == "more" or last == "most" and word == "read" then return true end
        last = word
    end
end

local function secure(address, base)
    if not address or address == "" then return end
    address = url.absolute(base, (address:gsub("^%s+", ""):gsub("%s+$", ""):gsub(" ", "%%20")))
    return http.valid(address) and address or nil
end

-- Pages often hold the real address apart until the image scrolls into view.
local function picture(attr, base)
    for _, size in ipairs({attr.width or "", attr.height or ""}) do
        if size:match("^[01]$") or size:match("^[01]px$") then return end
    end
    return secure(attr["data-src"], base) or secure(attr["data-lazy-src"], base) or secure(attr["data-original"], base)
        or secure(attr.src, base) or secure((attr["data-srcset"] or ""):match("%S+"), base)
        or secure((attr.srcset or ""):match("%S+"), base)
end

-- The smallest element that holds most of the prose around the densest group of paragraphs.
local function best(body)
    local scores, winner = {}, nil
    each(body, function(p)
        if (p.name ~= "p" and p.name ~= "pre") or not prose(p) then return end
        local score, share, node = math.min(p.length, 600) * (1 - linked(p)), 1, p.parent
        while node and share > 0.2 do
            scores[node] = (scores[node] or 0) + score * share
            if not winner or scores[node] > scores[winner] then winner = node end
            node, share = node.parent, share / 2
        end
    end)
    if not winner then return end
    -- Advertisements can split an article in several boxes, each one inside others.
    local limit = winner
    while limit and limit.name ~= "article" do limit = limit.parent end
    local node = winner
    while node and winner ~= limit do
        if node.paragraphs > winner.paragraphs * 1.05 then winner = node end
        if node == limit then break end
        node = node.parent
    end
    return winner
end

local function escape(s) return (s:gsub("[&<>\"]", {["&"]="&amp;", ["<"]="&lt;", [">"]="&gt;", ['"']="&quot;"})) end

-- The file name without the size that WordPress adds, to recognize the same picture.
local function file(address)
    return (address:gsub("[?#].*", ""):gsub(".*/", ""):gsub("%.%w+$", ""):gsub("%-%d+x%d+$", ""))
end

-- Sites that comment on articles of others, like Menéame, name the link to the article in their feed.
-- Its address, or nil if there is none.
function M.original(body, link)
    for attrs, label in body:gmatch("<[aA]%s([^>]*)>(.-)</[aA]>") do
        label = text.decode((label:gsub("<[^>]*>", ""))):lower():match("^%s*(.-)%s*$")
        if #label <= 40 and ((" " .. label .. " "):find("%Woriginal%W") or label == "[link]") then
            local href = tag(attrs .. ">", 1).href
            local address = href and http.secure(url.absolute(link, (href:gsub("%s+", ""))))
            if address and address ~= http.secure(link) then return address end
        end
    end
end

-- The article as simple HTML with absolute addresses, or nil if the page has none that can be recognized.
function M.extract(page, address, charset)
    page = decoded(page, charset)
    if not page then return end
    local body, lead = parse(page)
    lead = secure(lead, address)
    remove(body, function(node)
        local attr = node.attr
        if node.name == "img" then
            node.source = picture(attr, address)
            return not node.source
        end
        return dropped[node.name] or attr.hidden or attr["aria-hidden"] == "true"
            or attr.role == "navigation" or attr.role == "complementary"
    end)
    measure(body)
    local all = body.paragraphs
    -- Some sites give the whole page a name like these.
    remove(body, function(node) return boxes[node.name] and named(node) and node.paragraphs * 2 < all end)
    measure(body)
    local article = best(body)
    if not article then return end
    remove(article, function(node)
        -- The title is already above the text.
        return node.name == "h1" or groups[node.name] and node.length > 0 and linked(node) > 0.7
            and node.images == 0 and node.anchors > 2
    end)
    measure(article)
    if article.length < shortest then return end

    local out, before, first, shown = {}, 0, nil, false
    local function write(node)
        for _, child in ipairs(node) do
            if type(child) == "string" then
                out[#out+1] = escape(child)
                if child:find("%S") then before = before + #child end
            elseif child.name == "img" then
                first = first or before
                shown = shown or lead and file(child.source) == file(lead)
                out[#out+1] = '<img src="' .. escape(child.source) .. '">'
            else
                local name = child.name == "figcaption" and "p" or child.name
                if kept[name] then out[#out+1] = "<" .. name .. ">" end
                write(child)
                if kept[name] and not void[name] then out[#out+1] = "</" .. name .. ">"
                elseif blocks[name] or name == "td" or name == "th" then out[#out+1] = " " end
            end
        end
    end
    write(article)
    if lead and not shown and not (first and first <= 80) then table.insert(out, 1, '<img src="' .. escape(lead) .. '">') end
    return table.concat(out)
end

return M
