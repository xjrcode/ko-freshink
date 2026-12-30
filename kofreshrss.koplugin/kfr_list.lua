-- Article list with a source line, a bold headline and an excerpt per story.
-- Pages always hold whole stories, so nothing is skipped when turning them.
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen
local tr = require("kfr_i18n")

local List = InputContainer:extend{
    name = "kofreshrss_list",
    covers_fullscreen = true,
    title = "",
    tabs = nil,      -- {{text=, selected=, icon=, callback=}}
    rows = nil,      -- article records, already sorted
    first = 1,
    lines = 2,       -- excerpt lines
    photos = 0,      -- 0 hidden, 1 small, 2 large
    photo = nil,     -- row, width, height -> image or nil
    headline = nil,  -- row -> title
    describe = nil,  -- row -> source line
    on_open = nil, on_hold = nil, on_pass = nil, on_move = nil,
    on_title = nil, on_options = nil, on_close = nil,
}

local function box(text, face, bold, width, lines, color)
    local widget = TextBoxWidget:new{text=text, face=face, bold=bold, width=width, fgcolor=color}
    if #widget.vertical_string_list <= lines then return widget end
    local height = lines * widget.line_height_px
    widget:free()
    return TextBoxWidget:new{text=text, face=face, bold=bold, width=width, fgcolor=color,
        height=height, height_adjust=true, height_overflow_show_ellipsis=true}
end

function List:init()
    self.width, self.height = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{x=0, y=0, w=self.width, h=self.height}
    self.margin = Screen:scaleBySize(14)
    self.gap = Screen:scaleBySize(9)
    self.history = {}
    if Device:hasKeys() then
        local group = Device.input.group
        self.key_events.ListNext = {{group.PgFwd}}
        self.key_events.ListPrev = {{group.PgBack}}
        self.key_events.ListClose = {{group.Back}}
    end
    if Device:isTouchDevice() then
        for name, gesture in pairs({ListTap="tap", ListHold="hold", ListSwipe="swipe"}) do
            self.ges_events[name] = {GestureRange:new{ges=gesture, range=self.dimen}}
        end
    end
    self:build()
end

function List:header()
    local bar = TitleBar:new{
        width=self.width, fullscreen=true, align="left", title=self.title, show_parent=self,
        left_icon="appbar.menu", left_icon_tap_callback=function() self.on_options(self) end,
        close_callback=function() self:onListClose() end,
    }
    -- KOReader extends these tap zones below the bar, where our tabs are.
    for _, icon in ipairs({bar.left_button, bar.right_button}) do
        icon.padding_bottom = icon.padding
        icon:update()
        icon.button:resetLayout()
    end
    local tabs = HorizontalGroup:new{}
    local width = math.floor(self.width / #self.tabs)
    for _, tab in ipairs(self.tabs) do
        local button = Button:new{
            text=tab.text, width=width, bordersize=0, radius=0, margin=0, show_parent=self,
            text_font_size=17, text_font_bold=tab.selected or false,
            callback=function() tab.callback(self) end,
        }
        tabs[#tabs+1] = VerticalGroup:new{
            button,
            LineWidget:new{
                dimen=Geom:new{w=width, h=Screen:scaleBySize(3)},
                background=tab.selected and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            },
        }
    end
    return VerticalGroup:new{align="left", bar, tabs,
        LineWidget:new{dimen=Geom:new{w=self.width, h=Screen:scaleBySize(1)}, background=Blitbuffer.COLOR_BLACK}}
end

function List:story(row)
    local full = self.width - 2*self.margin
    local width, picture = full, nil
    if self.photos > 0 then
        local w, h = full, math.floor(full * 0.3)
        if self.photos == 1 then w = math.floor(full * 0.22); h = w end
        local image = self.photo(row, w, h)
        if image then
            picture = ImageWidget:new{image=image, image_disposable=true, width=w, height=h}
            if self.photos == 1 then width = full - w - self.margin end
        end
    end
    local color = row.read and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK
    local group = VerticalGroup:new{align="left",
        TextWidget:new{text=(row.starred and "★ " or "") .. self.describe(row),
            face=Font:getFace("cfont", 14), max_width=width, fgcolor=color},
        box((row.read and "" or "• ") .. self.headline(row), Font:getFace("cfont", 20), not row.read, width, 3, color),
    }
    if self.lines > 0 and (row.excerpt or "") ~= "" then
        group[#group+1] = box(row.excerpt, Font:getFace("cfont", 16), false, width, self.lines, color)
    end
    if picture and self.photos == 1 then
        -- The text keeps its width even when every line is short, so photographs line up.
        local text = FrameContainer:new{bordersize=0, padding=0, width=width, group}
        group = HorizontalGroup:new{align="top", text, HorizontalSpan:new{width=self.margin}, picture}
    elseif picture then
        group[#group+1] = VerticalSpan:new{width=self.gap}
        group[#group+1] = picture
    end
    return FrameContainer:new{bordersize=0, padding=0, padding_left=self.margin, padding_right=self.margin,
        padding_top=self.gap, padding_bottom=self.gap, group}
end

function List:build()
    if self[1] then self[1]:free() end
    local header = self:header()
    local footer = TextWidget:new{text=" ", face=Font:getFace("cfont", 14)}
    local footer_height = footer:getSize().h + self.gap
    local rule = Screen:scaleBySize(1)
    self.top = header:getSize().h
    local free = self.height - self.top - footer_height
    self.available = free
    self.first = math.max(1, math.min(self.first, #self.rows))
    local body = VerticalGroup:new{align="left", header}
    self.shown = {}
    local y, last = self.top, self.first - 1
    for i = self.first, #self.rows do
        local story = self:story(self.rows[i])
        local height = story:getSize().h + rule
        if height > free and last >= self.first then story:free() break end
        body[#body+1] = story
        body[#body+1] = LineWidget:new{dimen=Geom:new{w=self.width, h=rule}, background=Blitbuffer.COLOR_GRAY}
        self.shown[#self.shown+1] = {index=i, from=y, to=y+height}
        y, free, last = y + height, free - height, i
    end
    self.last = last
    if #self.rows == 0 then
        body[#body+1] = FrameContainer:new{bordersize=0, padding=self.margin*2,
            TextBoxWidget:new{text=tr("There are no articles in this view."), alignment="center",
                face=Font:getFace("cfont", 20), width=self.width-4*self.margin}}
        free = free - body[#body]:getSize().h
    else
        footer:setText(tr("%d–%d of %d", self.first, last, #self.rows))
    end
    body[#body+1] = VerticalSpan:new{width=math.max(0, free)}
    body[#body+1] = FrameContainer:new{bordersize=0, padding=0, padding_left=self.margin, footer}
    self[1] = FrameContainer:new{width=self.width, height=self.height, bordersize=0, padding=0, margin=0,
        background=Blitbuffer.COLOR_WHITE, body}
end

function List:refresh(mode)
    self:build()
    UIManager:setDirty(self, mode or "ui")
end

function List:move(first)
    self.first = first
    self.on_move(first)
    self:refresh("partial")
end

function List:onListNext()
    if #self.rows == 0 then return true end
    local passed = {}
    for i = self.first, self.last do passed[#passed+1] = self.rows[i] end
    if self.on_pass(passed) == false then return true end
    if self.last >= #self.rows then
        self:refresh() -- The last page stays, now showing its stories as read.
        return true
    end
    self.history[#self.history+1] = self.first
    self:move(self.last + 1)
    return true
end

function List:onListPrev()
    if self.first <= 1 then return true end
    local target = table.remove(self.history)
    if not target then
        target = self.first
        local used, rule = 0, Screen:scaleBySize(1)
        while target > 1 do
            local story = self:story(self.rows[target-1])
            used = used + story:getSize().h + rule
            story:free()
            if used > self.available and target < self.first then break end
            target = target - 1
        end
    end
    self:move(target)
    return true
end

function List:at(gesture)
    for _, item in ipairs(self.shown) do
        if gesture.pos.y >= item.from and gesture.pos.y < item.to then return self.rows[item.index] end
    end
end

function List:onListTap(_, gesture)
    local row = self:at(gesture)
    if row then self.on_open(row, self)
    elseif gesture.pos.y < self.top then self.on_title(self) end
    return true
end

function List:onListHold(_, gesture)
    local row = self:at(gesture)
    if row then self.on_hold(row, self) end
    return true
end

function List:onListSwipe(_, gesture)
    if gesture.direction == "west" or gesture.direction == "north" then return self:onListNext() end
    if gesture.direction == "east" or gesture.direction == "south" then return self:onListPrev() end
    return true
end

function List:onListClose()
    UIManager:close(self, "full")
    if self.on_close then self.on_close() end
    return true
end

return List
