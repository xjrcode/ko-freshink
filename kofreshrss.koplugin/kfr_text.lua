-- KOReader only decodes a few named entities. Feeds in Catalan, Spanish or
-- French often use the Latin-1 ones, so decode those before the numeric ones.
local util = require("util")
local M = {}

local entities = {
    ndash="–", mdash="—", lsquo="‘", rsquo="’", sbquo="‚", ldquo="“", rdquo="”", bdquo="„",
    hellip="…", bull="•", euro="€", trade="™", oelig="œ", OElig="Œ", dagger="†", prime="′",
    lsaquo="‹", rsaquo="›", minus="−", ensp=" ", emsp=" ", thinsp=" ", zwnj="", zwj="", shy="", nbsp=" ",
}
local code = 161
for name in ([[iexcl cent pound curren yen brvbar sect uml copy ordf laquo not - reg macr deg plusmn sup2 sup3
    acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring
    AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times
    Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave
    eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave
    uacute ucirc uuml yacute thorn yuml]]):gmatch("%S+") do
    -- Latin-1 code points take two bytes in UTF-8.
    if name ~= "-" then entities[name] = string.char(192 + math.floor(code / 64), 128 + code % 64) end
    code = code + 1
end
assert(code == 256)

local inline = {a=true, abbr=true, b=true, em=true, font=true, i=true, mark=true, s=true, small=true,
    span=true, strong=true, sub=true, sup=true, u=true}

function M.decode(text)
    return util.htmlEntitiesToUtf8((text:gsub("&(%w+);", entities)))
end

-- One line of plain text.
function M.plain(html)
    local text = html:gsub("<%s*[sS][tT][yY][lL][eE].-</%s*[sS][tT][yY][lL][eE]%s*>", "")
        :gsub("<%s*[sS][cC][rR][iI][pP][tT].-</%s*[sS][cC][rR][iI][pP][tT]%s*>", "")
        :gsub("<%s*/?%s*(%w*)[^>]*>", function(tag) return inline[tag:lower()] and "" or " " end)
    return (M.decode(text):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

return M
