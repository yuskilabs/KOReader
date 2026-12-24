--[[ Piezas con las que se construyen todas las pantallas del plugin: textos,
botones, casillas, imágenes y la página a pantalla completa. Están pensadas
para tinta electrónica: blanco y negro puros, trazos finos y sin animaciones. ]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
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
local RenderImage = require("ui/renderimage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Screen = Device.screen

local Piezas = {}

local FACES = { sans = "cfont", bold = "tfont", serif = "NotoSerif-Bold.ttf" }

Piezas.GRAY = Blitbuffer.COLOR_GRAY_5 or Blitbuffer.COLOR_DARK_GRAY
Piezas.LIGHT = Blitbuffer.COLOR_GRAY

function Piezas.px(n)
    return Screen:scaleBySize(n)
end
local px = Piezas.px

Piezas.MARGIN = px(16)

function Piezas.face(kind, size)
    local name = FACES[kind or "sans"]
    if kind == "serif" then name = "noto/" .. name end
    return Font:getFace(name, size) or Font:getFace("tfont", size)
end

-- Espacios y líneas ----------------------------------------------------------

function Piezas.vspace(n) return VerticalSpan:new{ width = px(n) } end
function Piezas.hspace(n) return HorizontalSpan:new{ width = px(n) } end

function Piezas.rule(width, color)
    return LineWidget:new{
        dimen = Geom:new{ w = width, h = math.max(1, px(0.7)) },
        background = color or Piezas.LIGHT,
    }
end

-- Alto de un grupo al que todavía se le van a añadir cosas. Los grupos guardan
-- su tamaño la primera vez que se miden, así que después hay que olvidarlo.
function Piezas.measure(group)
    local height = group:getSize().h
    group:resetLayout()
    return height
end

-- Textos ----------------------------------------------------------------------

-- Una línea, cortada con puntos suspensivos si no cabe.
function Piezas.line(text, options)
    return TextWidget:new{
        text = text,
        face = Piezas.face(options.kind, options.size or 16),
        fgcolor = options.color,
        max_width = options.width,
    }
end

-- Varias líneas; options.lines limita cuántas y options.height, cuánto alto.
function Piezas.text(text, options)
    local face = Piezas.face(options.kind, options.size or 16)
    local height = options.height
    if options.lines then
        local one = TextBoxWidget:new{ text = "X", face = face, width = options.width }
        local limit = one:getLineHeight() * options.lines
        one:free()
        height = height and math.min(height, limit) or limit
    end
    return TextBoxWidget:new{
        text = text,
        face = face,
        width = options.width,
        height = height,
        height_adjust = height and true or nil,
        height_overflow_show_ellipsis = height and true or nil,
        alignment = options.align or "left",
        fgcolor = options.color,
        bgcolor = options.background,
    }
end

-- Zona que se puede tocar -----------------------------------------------------

local Zona = InputContainer:extend{ callback = nil }

function Zona:init()
    self.dimen = self[1]:getSize()
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
    }
end

function Zona:onTap()
    if not self.callback then return end
    if G_reader_settings:nilOrTrue("flash_ui") then
        -- Destello breve para que se note el toque en la tinta electrónica.
        local d = self.dimen
        UIManager:widgetInvert(self, d.x, d.y, d.w, d.h)
        UIManager:setDirty(nil, "fast", d)
        UIManager:forceRePaint()
        UIManager:yieldToEPDC()
        UIManager:widgetInvert(self, d.x, d.y, d.w, d.h)
        UIManager:setDirty(nil, "ui", d)
    end
    self.callback()
    return true
end

function Piezas.tappable(widget, callback)
    return Zona:new{ callback = callback, widget }
end

-- Botones ---------------------------------------------------------------------

local BUTTON_HEIGHT = 46

-- spec: { text =, callback =, primary =, enabled =, weight = }. Sin callback
-- ni enabled es un simple rótulo ("2 de 5").
local function button(spec, width)
    if not spec.callback and spec.enabled == nil then
        return CenterContainer:new{
            dimen = Geom:new{ w = width, h = px(BUTTON_HEIGHT) },
            Piezas.line(spec.text, { size = 16, width = width }),
        }
    end
    local enabled = spec.enabled ~= false and spec.callback ~= nil
    local primary = spec.primary and enabled
    local border = px(1.2)
    local size = spec.primary and 20 or 17
    local label
    repeat -- si el texto no cabe, se encoge un poco antes que cortarlo
        if label then label:free() end
        label = Piezas.line(spec.text, {
            kind = "bold",
            size = size,
            width = width - px(12),
            color = primary and Blitbuffer.COLOR_WHITE
                or enabled and Blitbuffer.COLOR_BLACK or Piezas.LIGHT,
        })
        size = size - 1
    until size < 13 or not label:isTruncated()
    local frame = FrameContainer:new{
        bordersize = border,
        radius = px(8),
        padding = 0,
        margin = 0,
        color = enabled and Blitbuffer.COLOR_BLACK or Piezas.LIGHT,
        background = primary and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        CenterContainer:new{
            dimen = Geom:new{ w = width - 2 * border, h = px(BUTTON_HEIGHT) - 2 * border },
            label,
        },
    }
    return enabled and Piezas.tappable(frame, spec.callback) or frame
end

-- rows: filas de botones repartidas a lo ancho según su "weight".
function Piezas.buttons(rows, width)
    local gap = px(8)
    local group = VerticalGroup:new{ align = "center" }
    for i, row in ipairs(rows) do
        if i > 1 then table.insert(group, VerticalSpan:new{ width = gap }) end
        local total = 0
        for _, spec in ipairs(row) do total = total + (spec.weight or 1) end
        local free = width - gap * (#row - 1)
        local line = HorizontalGroup:new{}
        for j, spec in ipairs(row) do
            if j > 1 then table.insert(line, HorizontalSpan:new{ width = gap }) end
            table.insert(line, button(spec, math.floor(free * (spec.weight or 1) / total)))
        end
        table.insert(group, line)
    end
    return group
end

-- Imágenes ----------------------------------------------------------------------

-- Portada ajustada a un hueco sin deformarla. nil si no se puede abrir.
function Piezas.picture(file, max_w, max_h, border)
    border = border or px(1)
    max_w, max_h = max_w - 2 * border, max_h - 2 * border
    local scale = math.min(max_w / file.w, max_h / file.h)
    local w = math.max(1, math.floor(file.w * scale))
    local h = math.max(1, math.floor(file.h * scale))
    local ok, bb = pcall(RenderImage.renderImageFile, RenderImage, file.path, false, w, h)
    if not ok or not bb then return nil end
    return FrameContainer:new{
        bordersize = border,
        padding = 0,
        margin = 0,
        ImageWidget:new{ image = bb, image_disposable = true, width = w, height = h },
    }
end

-- Hueco con un texto, para cuando no hay portada.
function Piezas.placeholder(text, w, h)
    local border = px(1)
    return FrameContainer:new{
        bordersize = border,
        color = Piezas.LIGHT,
        padding = 0,
        margin = 0,
        CenterContainer:new{
            dimen = Geom:new{ w = w - 2 * border, h = h - 2 * border },
            Piezas.text(text, { size = 15, width = w - px(20), align = "center", color = Piezas.GRAY }),
        },
    }
end

-- Página a pantalla completa ----------------------------------------------------

--[[ Las pantallas heredan de Pagina y definen body(width, height), que
devuelve el contenido. Opciones:
  title, subtitle   textos de la barra superior
  menu_callback     muestra el icono ☰ a la izquierda
  close_callback    al tocar la X o la tecla Atrás
  footer            filas de botones, o función que las devuelve
  turn(delta)       al deslizar o con los botones de pasar página ]]
local Pagina = InputContainer:extend{
    covers_fullscreen = true,
    title = "",
}
Piezas.Pagina = Pagina

function Pagina:init()
    self.width, self.height = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    if Device:hasKeys() then
        self.key_events.Leave = { { Device.input.group.Back } }
        if self.turn then
            self.key_events.TurnForward = { { Device.input.group.PgFwd } }
            self.key_events.TurnBack = { { Device.input.group.PgBack } }
        end
    end
    if self.turn then
        self.ges_events.Swipe = {
            GestureRange:new{ ges = "swipe", range = function() return self.dimen end },
        }
    end
    self:build()
end

function Pagina:build()
    local bar = TitleBar:new{
        width = self.width,
        fullscreen = true,
        align = "center",
        title = self.title,
        title_face = Piezas.face("bold", 20),
        title_shrink_font_to_fit = true,
        subtitle = self.subtitle,
        with_bottom_line = true,
        left_icon = self.menu_callback and "appbar.menu" or nil,
        left_icon_tap_callback = self.menu_callback,
        close_callback = function() self:onLeave() end,
        show_parent = self,
    }
    local rows = type(self.footer) == "function" and self:footer() or self.footer
    local inner = self.width - 2 * Piezas.MARGIN
    local foot = VerticalGroup:new{ align = "center" }
    if rows then
        table.insert(foot, Piezas.buttons(rows, inner))
        table.insert(foot, Piezas.vspace(14))
    end
    local room = self.height - bar:getSize().h - foot:getSize().h
    self[1] = FrameContainer:new{
        width = self.width,
        height = self.height,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        margin = 0,
        VerticalGroup:new{
            align = "center",
            bar,
            CenterContainer:new{
                dimen = Geom:new{ w = self.width, h = room },
                self:body(inner, room),
            },
            foot,
        },
    }
end

-- Vuelve a dibujar la página después de cambiar algo.
function Pagina:refresh(mode)
    if self[1] then self[1]:free() end
    self:build()
    UIManager:setDirty(self, mode or "ui")
end

function Pagina:onShow()
    -- Los toques dados mientras se abría eran para la pantalla anterior.
    Device.input:inhibitInputUntil(true)
    UIManager:setDirty(self, "full")
    return true
end

function Pagina:onCloseWidget()
    if self[1] then self[1]:free() end
    UIManager:setDirty(nil, "ui")
end

function Pagina:onLeave()
    if self.close_callback then self.close_callback() end
    return true
end

function Pagina:onSwipe(_, gesture)
    if gesture.direction == "west" then self:turn(1) return true end
    if gesture.direction == "east" then self:turn(-1) return true end
end

function Pagina:onTurnForward() self:turn(1) return true end
function Pagina:onTurnBack() self:turn(-1) return true end

return Piezas
