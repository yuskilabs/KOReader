--[[ Base de las pantallas: coloca piezas, las dibuja y reparte los toques. ]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local Sagas = require("kozy.sagas")

local ICONOS = debug.getinfo(1, "S").source:match("^@(.*)/kozy/[^/]*$") .. "/iconos/"

local RADIO = 10 -- esquinas, a juego con los dibujos

-- Lo que hay debajo de las esquinas de una portada, mientras se dibuja encima.
local esquinas = {}

-- Cuántos puntos quedan fuera de la curva en cada línea, desde el borde.
local curvas = {}
local function curva(r)
    if not curvas[r] then
        curvas[r] = {}
        for i = 1, r do
            local d = r - i + 0.5
            curvas[r][i] = math.floor(r - math.sqrt(r * r - d * d) + 0.5)
        end
    end
    return curvas[r]
end

local function guardarEsquinas(bb, x, y, w, h, r)
    local lado = 2 * r
    if not esquinas.bb or esquinas.lado ~= lado or esquinas.tipo ~= bb:getType() then
        if esquinas.bb then esquinas.bb:free() end
        esquinas.bb, esquinas.lado, esquinas.tipo = Blitbuffer.new(lado, lado, bb:getType()), lado, bb:getType()
    end
    local g = esquinas.bb
    g:blitFrom(bb, 0, 0, x, y, r, r)
    g:blitFrom(bb, r, 0, x + w - r, y, r, r)
    g:blitFrom(bb, 0, r, x, y + h - r, r, r)
    g:blitFrom(bb, r, r, x + w - r, y + h - r, r, r)
end

local function devolverEsquinas(bb, x, y, w, h, r)
    local g = esquinas.bb
    for i, n in ipairs(curva(r)) do
        if n > 0 then
            bb:blitFrom(g, x, y + i - 1, 0, i - 1, n, 1)
            bb:blitFrom(g, x + w - n, y + i - 1, 2 * r - n, i - 1, n, 1)
            bb:blitFrom(g, x, y + h - i, 0, 2 * r - i, n, 1)
            bb:blitFrom(g, x + w - n, y + h - i, 2 * r - n, 2 * r - i, n, 1)
        end
    end
end

local Lienzo = InputContainer:extend{
    NEGRO = Blitbuffer.COLOR_BLACK, BLANCO = Blitbuffer.COLOR_WHITE,
    GRIS = Blitbuffer.COLOR_GRAY_4, CLARO = Blitbuffer.COLOR_LIGHT_GRAY,
    FONDO = Blitbuffer.COLOR_GRAY_E,
    dx = 0, dy = 0, -- dónde empieza, si no ocupa toda la pantalla
}

function Lienzo:preparar()
    self.ancho, self.alto = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.ancho, h = self.alto }
    self.u = math.min(self.ancho / 1072, self.alto / 1448) -- medidas pensadas en un Voyage
    self.ges_events = {
        Tocar = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Mantener = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    self:vaciar()
end

--[[ Lo que la pantalla no usa sigue su camino hacia el explorador, que está
debajo: así funcionan el menú superior, los gestos de la biblioteca y los atajos.
Menos los toques en los libros y el paso de página, que allí no se ven. ]]
function Lienzo:reenviar()
    local fm = self.ui
    self.active_widgets = { {
        handleEvent = function(_, event)
            if event.handler == "onGesture" then
                local ges = event.args[1]
                for _, zona in ipairs(fm._ordered_touch_zones) do
                    if zona.def.id ~= "filemanager_swipe" and zona.gs_range:match(ges) and zona.handler(ges) then
                        return true
                    end
                end
                return fm.menu:onGesture(ges)
            elseif event.handler:match("^onKey") then
                return false
            end
            return fm:handleEvent(event)
        end,
    } }
end

-- Lo mismo que px, sin tener una pantalla abierta.
function Lienzo.medida(n)
    return math.floor(n * math.min(Screen:getWidth() / 1072, Screen:getHeight() / 1448) + 0.5)
end

function Lienzo:px(n)
    return math.floor(n * self.u + 0.5)
end

function Lienzo:letra(nombre, n)
    return Font:getFace(nombre, self:px(n) * 1000 / Screen:scaleBySize(1000))
end

function Lienzo:poner(widget, x, y)
    self.piezas[#self.piezas + 1] = { widget, math.floor(x), math.floor(y) }
    return widget:getSize()
end

function Lienzo:texto(opciones)
    return TextWidget:new{
        text = opciones[1], face = self:letra(opciones.letra or "cfont", opciones.n),
        bold = opciones.negrita, fgcolor = opciones.color or self.NEGRO,
        max_width = opciones.w, padding = 0,
    }
end

-- Texto de varias líneas que se corta con puntos suspensivos.
function Lienzo:parrafo(opciones)
    return TextBoxWidget:new{
        text = opciones[1], face = self:letra(opciones.letra or "cfont", opciones.n),
        bold = opciones.negrita, width = opciones.w, height = opciones.h,
        height_adjust = opciones.h and true, height_overflow_show_ellipsis = opciones.h and true,
        alignment = opciones.centro and "center" or "left", line_height = opciones.linea or 0.3,
        bgcolor = opciones.fondo or self.BLANCO, fgcolor = opciones.color or self.NEGRO,
    }
end

function Lienzo:icono(nombre, lado, alto)
    return ImageWidget:new{
        file = ICONOS .. nombre .. ".svg", width = lado, height = alto or lado,
        alpha = true, original_in_nightmode = false,
    }
end

function Lienzo:zona(x, y, w, h, tocar, mantener, marcar)
    self.zonas[#self.zonas + 1] = {
        dimen = Geom:new{ x = math.floor(x), y = math.floor(y), w = math.floor(w), h = math.floor(h) },
        tocar = tocar, mantener = mantener, marcar = marcar,
    }
end

function Lienzo:caja(x, y, w, h, color, borde)
    self.cajas[#self.cajas + 1] = { math.floor(x), math.floor(y), math.floor(w), math.floor(h), color, borde }
end

function Lienzo:radio()
    return self:px(RADIO)
end

-- Una pieza que se dibuja con `pintar(bb, x, y)`, en su orden.
function Lienzo:dibujo(x, y, w, h, pintar)
    self:poner({
        getSize = function() return { w = w, h = h } end,
        paintTo = function(_, bb, px, py) pintar(bb, px, py) end,
    }, x, y)
end

-- Recuadro que se dibuja en su orden, para portadas que se tapan unas a otras.
function Lienzo:recuadro(x, y, w, h, fondo, color, grosor)
    local r = self:radio()
    grosor = grosor or math.max(1, self:px(2))
    color = color or self.GRIS
    self:dibujo(x, y, w, h, function(bb, px, py)
        if fondo then bb:paintRoundedRect(px, py, w, h, fondo, r) end
        bb:paintBorder(px, py, w, h, grosor, color, r)
    end)
end

-- Rectángulo sin borde ni esquinas redondas.
function Lienzo:franja(x, y, w, h, color)
    self:dibujo(x, y, w, h, function(bb, px, py) bb:paintRect(px, py, w, h, color) end)
end

-- La portada apoyada abajo en su hueco; sin portada, el título en un recuadro.
-- Lo que ponga `encima(x, y, w, h)` se recorta con sus esquinas.
-- Devuelve dónde ha quedado: x, y, ancho y alto.
function Lienzo:portada(ficha, x, y, w, h, letra, encima)
    local r = self:radio()
    if ficha.bb then
        local bw, bh = ficha.bb:getWidth(), ficha.bb:getHeight()
        local cx, cy = x + math.floor((w - bw) / 2), y + h - bh
        self:dibujo(cx, cy, bw, bh, function(bb, px, py) guardarEsquinas(bb, px, py, bw, bh, r) end)
        self:poner(ImageWidget:new{ image = ficha.bb, image_disposable = false }, cx, cy)
        if encima then encima(cx, cy, bw, bh) end
        self:dibujo(cx, cy, bw, bh, function(bb, px, py) devolverEsquinas(bb, px, py, bw, bh, r) end)
        self:recuadro(cx, cy, bw, bh)
        return cx, cy, bw, bh
    end
    self:dibujo(x, y, w, h, function(bb, px, py)
        guardarEsquinas(bb, px, py, w, h, r)
        bb:paintRect(px, py, w, h, self.BLANCO)
    end)
    if letra then
        local borde = self:px(16)
        local titulo = self:parrafo{ ficha.titulo, n = letra, w = w - 2 * borde, h = self:px(200), centro = true }
        self:poner(titulo, x + borde, y + math.floor((h - titulo:getSize().h) / 2))
    end
    if encima then encima(x, y, w, h) end
    self:dibujo(x, y, w, h, function(bb, px, py) devolverEsquinas(bb, px, py, w, h, r) end)
    self:recuadro(x, y, w, h)
    return x, y, w, h
end

-- Las etiquetas encogen con las portadas, sin dejar de leerse.
function Lienzo:escala(w)
    return math.max(0.72, math.min(1.2, w / self:px(219)))
end

-- Un número centrado en la parte alta (`hueco`) de su dibujo.
function Lienzo:etiqueta(dibujo, numero, x, y, w, h, hueco)
    self:poner(self:icono(dibujo, w, h), x, y)
    local s = tostring(numero)
    local n = w / self.u * (#s <= 2 and 0.52 or #s == 3 and 0.42 or 0.33)
    if dibujo == "etiqueta_saga" and #s <= 2 then n = n * 1.15 end
    local texto = self:texto{ s, n = n, negrita = true }
    local tam = texto:getSize()
    self:poner(texto, x + (w - tam.w) / 2, y + (hueco - tam.h) / 2)
end

-- El número de un libro en su saga, colgado de su portada de ancho `w`.
function Lienzo:etiquetaSaga(ficha, settings, x, y, w)
    if not settings:nilOrTrue("etiqueta_saga") then return end
    local num = ficha.serie_num
    if not ficha.serie then num = select(2, Sagas.delNombre(ficha.file:match("([^/]+)$"))) end
    if not num then return end
    local f = self:escala(w)
    self:etiqueta("etiqueta_saga", num, x + self:px(24 * f), y, self:px(40 * f), self:px(52 * f), self:px(41 * f))
end

-- La sinopsis entera, en una ventana que se desliza.
function Lienzo:verSinopsis(ficha)
    local ventana
    ventana = require("ui/widget/textviewer"):new{
        title = ficha.titulo, text = ficha.sinopsis, text_type = "book_info",
        height = math.floor(self.alto * 0.7),
        add_default_buttons = false,
        buttons_table = { { { text = "Cerrar", callback = function() UIManager:close(ventana) end } } },
    }
    UIManager:show(ventana)
end

function Lienzo:paintTo(bb, x, y)
    local m = self.marco or self.dimen
    local r, grosor = self:radio(), math.max(1, self:px(2))
    bb:paintRoundedRect(x + m.x, y + m.y, m.w, m.h, self.BLANCO, self.redondo and r)
    for _, c in ipairs(self.cajas) do
        if not c[6] then -- las barras, menos redondas; las rayas finas, nada
            local fino = math.min(c[3], c[4])
            bb:paintRoundedRect(x + c[1], y + c[2], c[3], c[4], c[5], fino > 2 * grosor and math.min(r, math.floor(fino / 3)))
        end
    end
    for _, pieza in ipairs(self.piezas) do pieza[1]:paintTo(bb, x + pieza[2], y + pieza[3]) end
    for _, c in ipairs(self.cajas) do
        if c[6] then bb:paintBorder(x + c[1], y + c[2], c[3], c[4], grosor, c[5], r) end
    end
end

function Lienzo:zonaEn(ges)
    for _, zona in ipairs(self.zonas) do
        local d = zona.dimen
        local x, y = ges.pos.x - self.dx - d.x, ges.pos.y - self.dy - d.y
        if x >= 0 and y >= 0 and x < d.w and y < d.h then return zona end
    end
end

function Lienzo:onTocar(_, ges)
    local zona = self:zonaEn(ges)
    if not zona or not zona.tocar then return false end
    if zona.marcar and G_reader_settings:nilOrTrue("flash_ui") then
        local d = Geom:new{ x = zona.dimen.x + self.dx, y = zona.dimen.y + self.dy, w = zona.dimen.w, h = zona.dimen.h }
        UIManager:forceRePaint() -- por si quedaba algo pendiente de dibujar
        Screen.bb:invertRect(d.x, d.y, d.w, d.h)
        UIManager:setDirty(nil, "fast", d)
        UIManager:forceRePaint()
        Screen.bb:invertRect(d.x, d.y, d.w, d.h)
        UIManager:setDirty(nil, "ui", d)
    end
    zona.tocar()
    return true
end

function Lienzo:onMantener(_, ges)
    local zona = self:zonaEn(ges)
    if not zona or not zona.mantener then return false end
    zona.mantener()
    return true
end

-- Libera lo dibujado y deja la pantalla lista para componerla otra vez.
function Lienzo:vaciar()
    for _, pieza in ipairs(self.piezas or {}) do
        if pieza[1].free then pieza[1]:free() end
    end
    self.piezas, self.cajas, self.zonas = {}, {}, {}
end

return Lienzo
