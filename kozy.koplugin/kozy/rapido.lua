--[[ Accesos rápidos al leer: la primera pestaña del menú de arriba de KOReader.

Solo existe mientras el menú está abierto. ]]

local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local Atajos = require("kozy.atajos")
local Lienzo = require("kozy.lienzo")
local Lomo = require("kozy.lomo")
local Portadas = require("kozy.portadas")

local ICONOS = require("ffi/util").realpath(debug.getinfo(1, "S").source:match("^@(.*)/kozy/[^/]*$") .. "/iconos")

local Rapido = Lienzo:extend{
    plugin = nil,
    menu = nil, -- el TouchMenu que lo contiene
    ancho_util = nil,
}

function Rapido:init()
    self:preparar()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.ancho_util, h = self:px(378) }
    -- Sin pisar la línea de las pestañas, que asoma por arriba.
    local hueco = self:px(12)
    self.marco = Geom:new{ x = 0, y = hueco, w = self.ancho_util, h = self.dimen.h - hueco }
    local function range() return self.dimen end
    self.ges_events.Tocar = { GestureRange:new{ ges = "tap", range = range } }
    self.ges_events.Mantener = { GestureRange:new{ ges = "hold", range = range } }

    local ui = self.plugin.ui
    self.file = ui.document.file
    self.pw, self.ph = self:px(219), self:px(322) -- las mismas que la biblioteca
    self.ficha = Portadas.leer(self.file, self.pw, self.ph)
    if not self.ficha then
        self.ficha = Portadas.provisional(self.file)
        Portadas.preparar({ { file = self.file, w = self.pw, h = self.ph } }, function()
            if self.cerrado then return end
            self.ficha = Portadas.leer(self.file, self.pw, self.ph) or self.ficha
            Lomo.poner(self.ficha, self.plugin.settings)
            self:recargar()
        end, function() return not self.cerrado end)
    end
    Lomo.poner(self.ficha, self.plugin.settings)
    self:componer()
    self.plugin.rapido = self
end

function Rapido:componer()
    local ui, m = self.plugin.ui, self:px(28)
    self:portada(self.ficha, m, m, self.pw, self.ph, 26)
    local x = m + self.pw + self:px(36)
    local w = self.ancho_util - x - m
    local props = ui.doc_props or {}
    self:poner(self:texto{ props.display_title or self.ficha.titulo, n = 36, negrita = true, w = w }, x, self:px(20))
    self:poner(self:texto{ ((props.authors or ""):gsub("\n", ", ")), n = 28, w = w }, x, self:px(70))
    local pagina, paginas = ui:getCurrentPage() or 1, math.max(1, ui.document:getPageCount() or 1)
    self:poner(self:texto{ string.format("Página %d de %d · %d %%", pagina, paginas, math.floor(100 * pagina / paginas)),
        n = 26, color = self.GRIS, w = w }, x, self:px(114))
    self:caja(x, self:px(164), w, self:px(8), self.CLARO)
    self:caja(x, self:px(164), math.max(1, w * math.min(1, pagina / paginas)), self:px(8), self.GRIS)

    local lista = Atajos.leer(self.plugin)
    local celda, lado, icono = w / Atajos.total_lectura, self:px(96), self:px(50)
    local y = self:px(200)
    for i = 1, Atajos.total_lectura do
        local atajo = lista[i]
        local nombre, dibujo = Atajos.aspecto(atajo, self.plugin)
        local cx = x + (i - 1) * celda
        self:poner({
            getSize = function() return { w = lado, h = lado } end,
            paintTo = function(_, bb, px, py) bb:paintRoundedRect(px, py, lado, lado, self.FONDO, math.floor(lado / 2)) end,
        }, cx + (celda - lado) / 2, y)
        self:poner(self:icono(dibujo or "anadir", icono), cx + (celda - icono) / 2, y + (lado - icono) / 2)
        if nombre then
            local texto = self:texto{ nombre, n = 23, w = math.floor(celda) - self:px(4) }
            self:poner(texto, cx + (celda - texto:getSize().w) / 2, y + lado + self:px(8))
        end
        self:zona(cx, y - self:px(14), celda, self.dimen.h - y + self:px(14), function()
            if nombre then self:lanzar(atajo) else Atajos.elegirAccion(self.plugin, i) end
        end, function() Atajos.editar(self.plugin, i) end)
    end
end

function Rapido:lanzar(atajo)
    local ventana = self.menu.show_parent
    if Atajos.conmuta(atajo) then
        -- El menú sigue abierto: la orden tiene que llegar al libro, que está debajo.
        ventana.active_widgets = { self.plugin.ui }
        Atajos.ejecutar(atajo)
        ventana.active_widgets = nil
        self.plugin:actualizarEstado()
    else
        self.menu:closeMenu()
        self.plugin.ui:handleEvent(Event:new("CloseConfigMenu")) -- el de abajo suele abrirse a la vez
        UIManager:nextTick(Atajos.ejecutar, atajo)
    end
end

function Rapido:recargar()
    if self.cerrado then return end
    self:vaciar()
    self:componer()
    UIManager:setDirty(self.menu.show_parent, "ui", self.dimen)
end

function Rapido:getSize()
    return self.dimen
end

function Rapido:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.dx, self.dy = x, y
    Lienzo.paintTo(self, bb, x, y)
end

-- Al cambiar de pestaña o cerrar el menú.
function Rapido:free()
    if self.cerrado then return end
    self.cerrado = true
    self:vaciar()
    if self.ficha.bb then self.ficha.bb:free() end
    if self.plugin.rapido == self then self.plugin.rapido = nil end
end

function Rapido:onCloseWidget()
    self:free()
end

-- KOReader dibuja la pestaña como una lista de una línea; aquí se cambia esa línea.
local preparado
local function prepararMenu()
    if preparado then return end
    preparado = true
    local TouchMenu = require("ui/widget/touchmenu")
    local updateItems = TouchMenu.updateItems
    TouchMenu.updateItems = function(menu, ...)
        updateItems(menu, ...)
        local plugin = menu.item_table and menu.item_table.kozy
        if not plugin then return end
        local grupo = menu.item_group
        local antes = grupo[2]:getSize().h
        grupo[2]:free()
        grupo[2] = Rapido:new{ plugin = plugin, menu = menu, ancho_util = menu.item_width }
        grupo:resetLayout()
        table.remove(menu.layout, 2)
        menu.dimen.h = menu.dimen.h - antes + grupo[2]:getSize().h
    end
end

local M = {}

function M.poner(plugin)
    local menu = plugin.ui.menu
    local mostrar, pestana = menu.onShowMenu, menu._getTabIndexFromLocation
    -- Se pone o se quita al abrir el menú, nunca con él abierto.
    local function alDia()
        if not menu.tab_item_table then menu:setUpdateItemTable() end
        local tabla = menu.tab_item_table
        local puesta = tabla[1].kozy ~= nil
        if puesta == plugin.settings:nilOrTrue("rapido") then return puesta end
        if puesta then
            table.remove(tabla, 1)
            return false
        end
        prepararMenu()
        table.insert(tabla, 1, {
            -- KOReader busca los dibujos en sus carpetas: se sube desde ahí hasta la de KOzy.
            icon = ("../"):rep(16) .. ICONOS:sub(2) .. "/regular",
            kozy = plugin,
            { text = "KOzy" },
        })
        return true
    end
    menu.onShowMenu = function(...)
        alDia()
        return mostrar(...)
    end
    -- Al abrirlo desde el centro o la izquierda salen los accesos; desde la derecha, como siempre.
    menu._getTabIndexFromLocation = function(este, ges)
        if alDia() and ges and ges.pos.x <= Screen:getWidth() * 2 / 3 then return 1 end
        return pestana(este, ges)
    end
end

return M
