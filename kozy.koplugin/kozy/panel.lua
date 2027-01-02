--[[ Panel de botones con dibujo, sobre la pantalla. Se cierra al tocar fuera. ]]

local Geom = require("ui/geometry")
local Lienzo = require("kozy.lienzo")
local UIManager = require("ui/uimanager")

local Panel = Lienzo:extend{
    name = "kozy_panel",
    redondo = true,
    titulo = nil,
    columnas = 4,
    items = nil, -- { { icono = o letra =, texto =, tocar = , actual = }, ... }
}

function Panel:init()
    self:preparar()
    local margen, borde = self:px(40), self:px(24)
    local w = self.ancho - 2 * margen
    local celda = (w - 2 * borde) / self.columnas
    local con_texto = self.items[1].texto ~= nil
    local alto = con_texto and self:px(164) or self:px(130)
    local cabecera = self:px(92)
    local h = cabecera + math.ceil(#self.items / self.columnas) * alto + borde
    local x, y = margen, self.alto - h - self:px(144)
    self.marco = Geom:new{ x = x, y = y, w = w, h = h }
    self:caja(x, y, w, h, self.NEGRO, true)
    self:poner(self:texto{ self.titulo, n = 34, negrita = true, w = w - 2 * borde }, x + borde + self:px(12), y + self:px(28))
    local lado = self:px(56)
    for i, item in ipairs(self.items) do
        local cx = x + borde + ((i - 1) % self.columnas) * celda
        local cy = y + cabecera + math.floor((i - 1) / self.columnas) * alto
        if item.actual then self:caja(cx + self:px(6), cy, celda - self:px(12), alto - self:px(8), self.FONDO) end
        if item.letra then
            local letra = self:texto{ item.letra, n = 38, negrita = true }
            local tam = letra:getSize()
            self:poner(letra, cx + (celda - tam.w) / 2, cy + (alto - self:px(8) - tam.h) / 2)
        else
            self:poner(self:icono(item.icono, lado), cx + (celda - lado) / 2, cy + self:px(con_texto and 14 or 33))
        end
        if con_texto then
            local texto = self:parrafo{ item.texto, n = 25, w = celda - self:px(16), h = self:px(70), centro = true, linea = 0.1,
                fondo = item.actual and self.FONDO }
            self:poner(texto, cx + self:px(8), cy + self:px(80))
        end
        self:zona(cx, cy, celda, alto, function()
            UIManager:close(self)
            item.tocar()
        end)
    end
end

function Panel:onTocar(arg, ges)
    if not Lienzo.onTocar(self, arg, ges) and not ges.pos:intersectWith(self.marco) then UIManager:close(self) end
    return true
end

function Panel:onShow()
    UIManager:setDirty(self, "ui", self.marco)
end

function Panel:onCloseWidget()
    self:vaciar()
    UIManager:setDirty(nil, "ui", self.marco)
end

function Panel.abrir(opciones)
    UIManager:show(Panel:new(opciones))
end

return Panel
