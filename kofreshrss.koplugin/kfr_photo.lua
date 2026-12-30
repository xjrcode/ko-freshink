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
