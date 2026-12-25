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
    local group
    local function add(widget, gap)
        if #group > 0 then table.insert(group, Piezas.vspace(gap or 6)) end
        table.insert(group, widget)
    end
    local long = #book.title > 45
    local saga = book:sagaText()
    -- Si con todas las líneas no cabe, se recorta primero el título.
    for lines = 4, 1, -1 do
        group = VerticalGroup:new{ align = "left" }
        add(Piezas.text(book.title, { kind = "serif", size = long and 21 or 25, width = width, lines = lines }))
        if #book.authors > 0 then
            add(Piezas.text(table.concat(book.authors, ", "), { size = 18, width = width, lines = lines > 2 and 2 or 1 }), 6)
        end
        if saga then
            add(Piezas.rule(px(36), nil), 9)
            add(Piezas.text(saga, { kind = "bold", size = 17, width = width, lines = 2 }), 7)
        end
        if Piezas.measure(group) <= height then break end
        if lines > 1 then group:free() end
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

-- De dónde sale cada cosa. Va al lado de la portada, debajo del título, para no
-- quitarle sitio a la sinopsis.
function Ficha:origin(width)
    local book = self.book
    local group = VerticalGroup:new{ align = "left" }
    local function add(text)
        table.insert(group, Piezas.line(text, { size = 13, width = width, color = Piezas.GRAY }))
    end
    add("Datos: " .. Fuentes.name(book.data_from))
    if book.synopsis then
        add("Sinopsis: " .. Fuentes.name(book.synopsis_from) .. (book.synopsis_translated and " (traducida)" or ""))
    end
    local cover = book.cover
    if cover and cover.file then
        add(("Portada: %s  ·  %d × %d"):format(book.coverLabel(cover), cover.file.w, cover.file.h))
    end
    return group
end

-- Título, autor y saga arriba; las fuentes, abajo, a la altura del pie de la portada.
function Ficha:side(width, height)
    local origin = self:origin(width)
    return VerticalGroup:new{
        align = "left",
        self:headline(width, height - origin:getSize().h),
        origin,
    }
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
        self:side(width - cover_w - gap, top),
    })
    table.insert(group, Piezas.vspace(12))
    local facts = self:facts(width)
    if facts then
        table.insert(group, facts)
        table.insert(group, Piezas.vspace(8))
    end

    -- Solo cuando algo ha fallado.
    local failed = self.missing and #self.missing > 0
        and Piezas.line("Sin respuesta: " .. table.concat(self.missing, ", "), { size = 14, width = width })
    local room = height - Piezas.measure(group) - (failed and failed:getSize().h or 0) - px(18)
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
    if failed then
        table.insert(group, Piezas.vspace(6))
        table.insert(group, failed)
    end

    return require("ui/widget/container/topcontainer"):new{
        dimen = Geom:new{ w = width, h = height },
        group,
    }
end

return Ficha
