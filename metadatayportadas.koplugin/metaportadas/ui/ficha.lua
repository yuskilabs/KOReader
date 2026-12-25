--[[ Pantalla principal: la ficha del libro tal y como va a quedar. Portada y
datos arriba, sinopsis debajo a todo lo ancho. ]]

local CenterContainer = require("ui/widget/container/centercontainer")
local Config = require("metaportadas.config")
local Fuentes = require("metaportadas.fuentes")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local Piezas = require("metaportadas.ui.piezas")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Texto = require("metaportadas.texto")
local VerticalGroup = require("ui/widget/verticalgroup")

local px = Piezas.px

local Ficha = Piezas.Pagina:extend{
    book = nil,       -- libro.lua
    on_cover = nil,   -- al tocar la portada
    on_edit = nil,    -- al tocar título, autor o saga
    missing = nil,    -- nombres de las fuentes que no respondieron
}

function Ficha:coverBlock(width, height)
    local cover = self.book.cover
    local picture = cover and cover.file and Piezas.picture(cover.file, width, height)
    return Piezas.tappable(picture or Piezas.placeholder("Sin portada", width, height), self.on_cover)
end

function Ficha:headline(width, height)
    local book = self.book
    local group = VerticalGroup:new{ align = "left" }
    local function add(widget, gap)
        if #group > 0 then table.insert(group, Piezas.vspace(gap or 6)) end
        table.insert(group, widget)
    end
    local long = #book.title > 45
    add(Piezas.text(book.title, { kind = "serif", size = long and 21 or 25, width = width, lines = 4 }))
    if #book.authors > 0 then
        add(Piezas.text(table.concat(book.authors, ", "), { size = 18, width = width, lines = 2 }), 6)
    end
    local saga = book:sagaText()
    if saga then
        add(Piezas.rule(px(36), nil), 9)
        add(Piezas.text(saga, { kind = "bold", size = 17, width = width, lines = 2 }), 7)
    end
    if #book.tags > 0 then
        local used = Piezas.measure(group)
        local free = height - used - px(12)
        if free > px(24) then
            add(Piezas.text(table.concat(book.tags, " · "), {
                size = 14, width = width, lines = 3, height = free, color = Piezas.GRAY,
            }), 10)
        end
    end
    return Piezas.tappable(LeftContainer:new{
        dimen = Geom:new{ w = width, h = height },
        group,
    }, self.on_edit)
end

-- Tira con los datos sueltos: páginas, año, valoración y editorial.
function Ficha:facts(width)
    local book = self.book
    local items = {}
    if book.rating then items[#items + 1] = { "★ " .. Texto.oneDecimal(book.rating), "Valoración" } end
    if book.pages then items[#items + 1] = { tostring(book.pages), "Páginas" } end
    -- Interesa cuándo se escribió; el de la edición, solo si no se sabe.
    if book.original_year then
        items[#items + 1] = { book.original_year, "Año original", 1.2 }
    elseif book.year then
        items[#items + 1] = { book.year, "Año" }
    end
    if book.publisher then items[#items + 1] = { book.publisher, "Editorial", 1.5 } end
    if #items == 0 then return nil end

    local total = 0
    for _, item in ipairs(items) do total = total + (item[3] or 1) end
    local height = px(52)
    local row = HorizontalGroup:new{}
    for i, item in ipairs(items) do
        local cell = math.floor((width - #items) * (item[3] or 1) / total)
        if i > 1 then
            table.insert(row, LineWidget:new{
                dimen = Geom:new{ w = 1, h = px(28) }, background = Piezas.LIGHT,
            })
        end
        table.insert(row, CenterContainer:new{
            dimen = Geom:new{ w = cell, h = height },
            VerticalGroup:new{
                align = "center",
                Piezas.line(item[1], { kind = "bold", size = 16, width = cell - px(10) }),
                Piezas.line(item[2], { size = 14, width = cell - px(10), color = Piezas.GRAY }),
            },
        })
    end
    return VerticalGroup:new{
        align = "center",
        Piezas.rule(width),
        row,
        Piezas.rule(width),
    }
end

function Ficha:origin(width)
    local book = self.book
    local group = VerticalGroup:new{ align = "left" }
    local function add(text, color)
        if #group > 0 then table.insert(group, Piezas.vspace(2)) end
        table.insert(group, Piezas.line(text, { size = 14, width = width, color = color }))
    end
    local from = "Datos: " .. Fuentes.name(book.data_from)
    if book.synopsis then
        from = from .. "  ·  Sinopsis: " .. Fuentes.name(book.synopsis_from)
            .. (book.synopsis_translated and " (traducida)" or "")
    end
    add(from, Piezas.GRAY)
    local cover = book.cover
    if cover and cover.file then
        add(("Portada: %s  ·  %d × %d"):format(book.coverLabel(cover), cover.file.w, cover.file.h), Piezas.GRAY)
    end
    if self.missing and #self.missing > 0 then add("Sin respuesta: " .. table.concat(self.missing, ", ")) end
    return group
end

function Ficha:body(width, height)
    local top = math.floor(math.min(height * 0.42, width * 0.36 * 1.5))
    local cover_w = math.floor(top / 1.5)
    local gap = px(16)

    local group = VerticalGroup:new{ align = "left", Piezas.vspace(12) }
    table.insert(group, HorizontalGroup:new{
        align = "top",
        LeftContainer:new{ dimen = Geom:new{ w = cover_w, h = top }, self:coverBlock(cover_w, top) },
        Piezas.hspace(16),
        self:headline(width - cover_w - gap, top),
    })
    table.insert(group, Piezas.vspace(12))
    local facts = self:facts(width)
    if facts then
        table.insert(group, facts)
        table.insert(group, Piezas.vspace(8))
    end

    local origin = self:origin(width)
    local room = height - Piezas.measure(group) - origin:getSize().h - px(18)
    if self.book.synopsis then
        self.scroller = ScrollTextWidget:new{
            text = self.book.synopsis,
            face = Piezas.face("sans", Config.get("text_size")),
            width = width,
            height = room,
            justified = true,
            dialog = self,
        }
        table.insert(group, self.scroller)
    else
        table.insert(group, CenterContainer:new{
            dimen = Geom:new{ w = width, h = room },
            Piezas.line("Ninguna fuente trae sinopsis", { size = 16, color = Piezas.GRAY }),
        })
    end
    table.insert(group, Piezas.vspace(6))
    table.insert(group, origin)

    return require("ui/widget/container/topcontainer"):new{
        dimen = Geom:new{ w = width, h = height },
        group,
    }
end

return Ficha
