--[[ Listas para elegir: tarjetas grandes (una por fuente) y filas compactas
(resultados de la búsqueda). También la pantalla de "Aplicar", con casillas. ]]

local Blitbuffer = require("ffi/blitbuffer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LeftContainer = require("ui/widget/container/leftcontainer")
local Piezas = require("metaportadas.ui.piezas")
local TopContainer = require("ui/widget/container/topcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

local px = Piezas.px
local Lista = {}

-- Tarjetas ----------------------------------------------------------------------

--[[ items: { heading =, text =, chosen =, callback = } (hasta 4). Se reparten
el alto de la pantalla, así que cuantas menos haya, más texto se ve. ]]
Lista.Tarjetas = Piezas.Pagina:extend{ items = nil, text_size = 17 }

function Lista.Tarjetas:card(item, width, height)
    local border = item.chosen and px(3) or px(1)
    local pad = px(12)
    local inner = width - 2 * (border + pad)
    local heading = Piezas.line((item.chosen and "✓ " or "") .. item.heading, { kind = "bold", size = 18, width = inner })
    local room = height - 2 * (border + pad) - heading:getSize().h - px(6)
    return Piezas.tappable(FrameContainer:new{
        bordersize = border,
        radius = px(10),
        padding = pad,
        margin = 0,
        background = Blitbuffer.COLOR_WHITE,
        TopContainer:new{
            dimen = Geom:new{ w = inner, h = height - 2 * (border + pad) },
            VerticalGroup:new{
                align = "left",
                heading,
                Piezas.vspace(6),
                LeftContainer:new{
                    dimen = Geom:new{ w = inner, h = room },
                    TopContainer:new{
                        dimen = Geom:new{ w = inner, h = room },
                        Piezas.text(item.text, { size = self.text_size, width = inner, height = room }),
                    },
                },
            },
        },
    }, item.callback)
end

function Lista.Tarjetas:body(width, height)
    local gap = 12
    local each = math.floor((height - px(gap) * (#self.items + 1)) / #self.items)
    each = math.min(each, math.floor(height * 0.42))
    local group = VerticalGroup:new{ align = "center" }
    for _, item in ipairs(self.items) do
        table.insert(group, Piezas.vspace(gap))
        table.insert(group, self:card(item, width, each))
    end
    return TopContainer:new{ dimen = Geom:new{ w = width, h = height }, group }
end

-- Filas ---------------------------------------------------------------------------

-- items: { title =, detail =, chosen =, callback = } o { header = "…" }.
Lista.Filas = Piezas.Pagina:extend{ items = nil, page = 1, actions = nil }

local ROW_HEIGHT = 62

function Lista.Filas:init()
    local Screen = require("device").screen
    -- Alto disponible aproximado: se deja sitio de sobra para barra y botones.
    self.per_page = math.max(3, math.floor((Screen:getHeight() - px(190)) / px(ROW_HEIGHT)))
    self.pages = math.max(1, math.ceil(#self.items / self.per_page))
    for i, item in ipairs(self.items) do
        if item.chosen then self.page = math.ceil(i / self.per_page) end
    end
    self.footer = function(this)
        local rows = {}
        if this.pages > 1 then
            rows[1] = {
                { text = "‹", enabled = this.page > 1, callback = function() this:turn(-1) end },
                { text = ("%d de %d"):format(this.page, this.pages) },
                { text = "›", enabled = this.page < this.pages, callback = function() this:turn(1) end },
            }
        end
        if this.actions then rows[#rows + 1] = this.actions end
        return #rows > 0 and rows or nil
    end
    Piezas.Pagina.init(self)
end

function Lista.Filas:turn(delta)
    local target = self.page + delta
    if target < 1 or target > self.pages then return end
    self.page = target
    self:refresh()
end

function Lista.Filas:body(width, height)
    local group = VerticalGroup:new{ align = "left" }
    local row_h = px(ROW_HEIGHT)
    local first = (self.page - 1) * self.per_page
    for i = first + 1, math.min(first + self.per_page, #self.items) do
        local item = self.items[i]
        local content
        if item.header then
            content = Piezas.line(item.header, { kind = "bold", size = 14, width = width, color = Piezas.GRAY })
        else
            content = VerticalGroup:new{
                align = "left",
                Piezas.line((item.chosen and "✓ " or "") .. item.title, { kind = "bold", size = 18, width = width }),
                Piezas.vspace(2),
                Piezas.line(item.detail, { size = 14, width = width, color = Piezas.GRAY }),
            }
        end
        local row = LeftContainer:new{ dimen = Geom:new{ w = width, h = row_h - px(1) }, content }
        table.insert(group, item.callback and Piezas.tappable(row, item.callback) or row)
        table.insert(group, Piezas.rule(width))
    end
    return TopContainer:new{ dimen = Geom:new{ w = width, h = height }, group }
end

-- Casillas --------------------------------------------------------------------------

-- items: { title =, detail =, on =, toggle = function(encendida) }
Lista.Casillas = Piezas.Pagina:extend{ items = nil }

local function checkbox(on)
    local side, border = px(24), px(2)
    return FrameContainer:new{
        bordersize = border,
        radius = px(5),
        padding = 0,
        margin = 0,
        background = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
        require("ui/widget/container/centercontainer"):new{
            dimen = Geom:new{ w = side, h = side },
            Piezas.line(on and "✓" or " ", { kind = "bold", size = 17, color = Blitbuffer.COLOR_WHITE }),
        },
    }
end

function Lista.Casillas:body(width, height)
    local group = VerticalGroup:new{ align = "left", Piezas.vspace(8) }
    local text_w = width - px(28) - px(16)
    for _, item in ipairs(self.items) do
        local row = HorizontalGroup:new{
            align = "center",
            checkbox(item.on),
            Piezas.hspace(16),
            VerticalGroup:new{
                align = "left",
                Piezas.line(item.title, { kind = "bold", size = 19, width = text_w }),
                Piezas.vspace(3),
                Piezas.text(item.detail, { size = 15, width = text_w, lines = 4, color = Piezas.GRAY }),
            },
        }
        local cell = LeftContainer:new{
            dimen = Geom:new{ w = width, h = row:getSize().h + px(28) },
            row,
        }
        table.insert(group, Piezas.tappable(cell, function()
            item.on = not item.on
            item.toggle(item.on)
            self:refresh()
        end))
        table.insert(group, Piezas.rule(width))
    end
    return TopContainer:new{ dimen = Geom:new{ w = width, h = height }, group }
end

return Lista
