-- Small copies of the article photographs for the list.
local RenderImage = require("ui/renderimage")
local M = {}
local WIDTH = 720

-- Save a reduced JPEG of the image. Returns false when it is not a usable photograph.
function M.store(bytes, path)
    local image = RenderImage:renderImageData(bytes, #bytes, false)
    if not image then return false end
    local width, height = image:getWidth(), image:getHeight()
    if width < 120 or height < 80 then image:free() return false end
    if width > WIDTH then
        image = RenderImage:scaleBlitBuffer(image, WIDTH, math.max(1, math.floor(height * WIDTH / width)))
    end
    local ok = image:writeToFile(path .. ".tmp", "jpg", 80)
    image:free()
    if not ok then os.remove(path .. ".tmp") return false end
    return os.rename(path .. ".tmp", path) and true or false
end

local function number(bytes, pos, size)
    local n = 0
    for i = size - 1, 0, -1 do n = n * 256 + (bytes:byte(pos + i) or 0) end
    return n
end

local function little(n, size)
    local out = {}
    for i = 1, size do out[i] = string.char(n % 256); n = math.floor(n / 256) end
    return table.concat(out)
end

-- The largest picture of a favicon.ico as PNG or BMP, because KOReader does not read that format.
-- Transparent parts become white. Any other file comes back as it is.
function M.unpack(bytes)
    if bytes:sub(1, 4) ~= "\0\0\1\0" then return bytes end
    local best, size, first
    for i = 0, math.min(number(bytes, 5, 2), 64) - 1 do
        local entry = 7 + 16 * i
        local width = bytes:byte(entry) or 0
        if width == 0 then width = 256 end
        local score = width * 100 + number(bytes, entry + 6, 2)
        if not best or score > best then
            best, size, first = score, number(bytes, entry + 8, 4), number(bytes, entry + 12, 4)
        end
    end
    local data = best and bytes:sub(first + 1, first + size) or ""
    if data:sub(1, 4) == "\137PNG" then return data end
    local width, height, depth = number(data, 5, 4), number(data, 9, 4) / 2, number(data, 15, 2)
    if number(data, 1, 4) ~= 40 or number(data, 17, 4) ~= 0 or width < 1 or width > 256
        or height < 1 or height > 256 or height % 1 > 0 or not ({[1]=1, [4]=1, [8]=1, [24]=1, [32]=1})[depth] then return end
    local palette = 41
    local colors = depth > 8 and 0 or number(data, 33, 4)
    if depth <= 8 and colors == 0 then colors = 2 ^ depth end
    local pixels = palette + 4 * colors
    local stride = math.floor((width * depth + 31) / 32) * 4
    local mask = pixels + stride * height
    local mask_stride = math.floor((width + 31) / 32) * 4
    if #data < mask - 1 then return end
    local alpha = false
    if depth == 32 then
        for i = 0, width * height - 1 do
            if data:byte(pixels + 4 * i + 3) > 0 then alpha = true break end
        end
    end
    local out, padding = {}, ("\0"):rep(-3 * width % 4)
    for y = 0, height - 1 do
        local line = pixels + stride * y
        for x = 0, width - 1 do
            local pos, opacity
            if depth >= 24 then pos = line + x * depth / 8
            else
                local byte = data:byte(line + math.floor(x * depth / 8))
                local shift = 8 - depth - x * depth % 8
                pos = palette + 4 * (math.floor(byte / 2 ^ shift) % 2 ^ depth)
            end
            if alpha then opacity = data:byte(pos + 3) / 255
            else
                local byte = data:byte(mask + mask_stride * y + math.floor(x / 8)) or 0
                opacity = math.floor(byte / 2 ^ (7 - x % 8)) % 2 == 1 and 0 or 1
            end
            for channel = 0, 2 do
                local value = data:byte(pos + channel) or 0
                out[#out+1] = string.char(math.floor(255 + (value - 255) * opacity + 0.5))
            end
        end
        out[#out+1] = padding
    end
    local body = table.concat(out)
    return "BM" .. little(54 + #body, 4) .. little(0, 4) .. little(54, 4) .. little(40, 4) .. little(width, 4)
        .. little(height, 4) .. little(1, 2) .. little(24, 2) .. little(0, 4) .. little(#body, 4) .. little(0, 16) .. body
end

-- Save the logo of a feed as a small PNG. Returns false when it is not a usable image.
function M.logo(bytes, path)
    bytes = M.unpack(bytes)
    local image = bytes and RenderImage:renderImageData(bytes, #bytes, false)
    if not image then return false end
    local width, height = image:getWidth(), image:getHeight()
    local scale = math.min(1, 96 / math.max(width, height))
    local w, h = math.max(1, math.floor(width * scale)), math.max(1, math.floor(height * scale))
    if scale < 1 then image = RenderImage:scaleBlitBuffer(image, w, h) end
    -- On white and square, because logos may be transparent.
    local Blitbuffer = require("ffi/blitbuffer")
    local side = math.max(w, h)
    local square = Blitbuffer.new(side, side, Blitbuffer.TYPE_BBRGB32)
    square:fill(Blitbuffer.COLOR_WHITE)
    square:pmulalphablitFrom(image, math.floor((side - w) / 2), math.floor((side - h) / 2), 0, 0, w, h)
    image:free()
    local ok = square:writeToFile(path .. ".tmp", "png")
    square:free()
    if not ok then os.remove(path .. ".tmp") return false end
    return os.rename(path .. ".tmp", path) and true or false
end

-- Fill the requested size, cutting what is left over on both sides.
function M.load(path, width, height)
    local image = RenderImage:renderImageFile(path, false)
    if not image then return end
    local scale = math.max(width / image:getWidth(), height / image:getHeight())
    local w = math.max(width, math.floor(image:getWidth() * scale + 0.5))
    local h = math.max(height, math.floor(image:getHeight() * scale + 0.5))
    image = RenderImage:scaleBlitBuffer(image, w, h)
    if w == width and h == height then return image end
    local Blitbuffer = require("ffi/blitbuffer")
    local cut = Blitbuffer.new(width, height, image:getType())
    cut:blitFrom(image, 0, 0, math.floor((w - width) / 2), math.floor((h - height) / 2), width, height)
    image:free()
    return cut
end

return M
