-- Portadas en cuadrícula de 2×2 y vista de una sola a pantalla completa.

local CenterContainer = require("ui/widget/container/centercontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local Libro = require("metaportadas.libro")
local Piezas = require("metaportadas.ui.piezas")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local px = Piezas.px
local PER_PAGE = 4

local function sizeText(cover)
    return ("%d × %d"):format(cover.file.w, cover.file.h)
end

-- Vista a pantalla completa ---------------------------------------------------

local Vista = Piezas.Pagina:extend{ covers = nil, index = 1, on_pick = nil }

function Vista:init()
    self:label()
    self.footer = function(this)
        return {{
            { text = "‹", enabled = this.index > 1, callback = function() this:turn(-1) end },
            { text = "Usar esta portada", primary = true, weight = 4, callback = function()
                this.on_pick(this.covers[this.index])
            end },
            { text = "›", enabled = this.index < #this.covers, callback = function() this:turn(1) end },
        }}
    end
    Piezas.Pagina.init(self)
end

function Vista:label()
    local cover = self.covers[self.index]
    self.title = ("Portada %d de %d"):format(self.index, #self.covers)
    self.subtitle = Libro.coverLabel(cover) .. "  ·  " .. sizeText(cover)
end

function Vista:turn(delta)
    local target = self.index + delta
    if target < 1 or target > #self.covers then return end
    self.index = target
    self:label()
    self:refresh("full")
end

function Vista:body(width, height)
    local cover = self.covers[self.index]
    return Piezas.picture(cover.file, width, height - px(20))
        or Piezas.placeholder("No se pudo abrir esta portada", width, height - px(20))
end

-- Cuadrícula --------------------------------------------------------------------

--[[ covers: portadas ya descargadas (con .file); current: la elegida ahora.
on_pick(cover) al decidirse por una; close_callback al salir sin elegir. ]]
local Galeria = Piezas.Pagina:extend{ covers = nil, current = nil, on_pick = nil, page = 1 }

function Galeria:init()
    self.pages = math.ceil(#self.covers / PER_PAGE)
    for i, cover in ipairs(self.covers) do
        if cover == self.current then self.page = math.ceil(i / PER_PAGE) end
    end
    if self.pages > 1 then
        self.footer = function(this)
            return {{
                { text = "‹ Anterior", enabled = this.page > 1, callback = function() this:turn(-1) end },
                { text = ("%d de %d"):format(this.page, this.pages) },
                { text = "Siguiente ›", enabled = this.page < this.pages, callback = function() this:turn(1) end },
            }}
        end
    end
    Piezas.Pagina.init(self)
end

function Galeria:turn(delta)
    local target = self.page + delta
    if target < 1 or target > self.pages then return end
    self.page = target
    self:refresh("full")
end

function Galeria:open(index)
    local view
    view = Vista:new{
        covers = self.covers,
        index = index,
        close_callback = function()
            -- Al volver, la cuadrícula muestra la página de la última que se vio.
            local page = math.ceil(view.index / PER_PAGE)
            UIManager:close(view)
            if page ~= self.page then
                self.page = page
                self:refresh("full")
            end
        end,
        on_pick = function(cover)
            UIManager:close(view)
            self.on_pick(cover)
        end,
    }
    UIManager:show(view)
end

function Galeria:cell(index, width, height)
    local cover = self.covers[index]
    if not cover then
        return CenterContainer:new{ dimen = Geom:new{ w = width, h = height }, Piezas.vspace(1) }
    end
    local chosen = cover == self.current
    local caption = VerticalGroup:new{
        align = "center",
        Piezas.vspace(5),
        Piezas.line((chosen and "✓ " or "") .. Libro.coverLabel(cover), {
            kind = "bold", size = 15, width = width - px(8),
        }),
        Piezas.line(sizeText(cover), { size = 14, color = Piezas.GRAY }),
    }
    local room = height - caption:getSize().h - px(12)
    local picture = Piezas.picture(cover.file, width - px(12), room, chosen and px(4) or nil)
        or Piezas.placeholder("No se pudo abrir", math.floor(room / 1.5), room)
    return Piezas.tappable(CenterContainer:new{
        dimen = Geom:new{ w = width, h = height },
        VerticalGroup:new{ align = "center", picture, caption },
    }, function() self:open(index) end)
end

function Galeria:body(width, height)
    local cell_w, cell_h = math.floor(width / 2), math.floor((height - px(8)) / 2)
    local first = (self.page - 1) * PER_PAGE
    return VerticalGroup:new{
        HorizontalGroup:new{ self:cell(first + 1, cell_w, cell_h), self:cell(first + 2, cell_w, cell_h) },
        HorizontalGroup:new{ self:cell(first + 3, cell_w, cell_h), self:cell(first + 4, cell_w, cell_h) },
    }
end

return Galeria
