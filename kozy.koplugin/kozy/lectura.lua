--[[ Lo que rodea al texto mientras lees: arriba, hora, tiempo de esta sesión,
capítulo y batería; abajo, el avance del libro y las páginas.

Se dibuja con cada página y nada más: no tiene reloj propio ni pide refrescos,
así que la hora y la batería se ponen al día al pasar página. El Wi-Fi, en
cuanto cambia, porque KOReader avisa. ]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local Screen = Device.screen

local NEGRO, BLANCO = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local LEIDO, POR_LEER = Blitbuffer.COLOR_GRAY_5, Blitbuffer.COLOR_GRAY
local LETRA = 26
local WIFI = "\xEE\xB2\xA8"

local Lectura = {}
Lectura.__index = Lectura

-- KOReader la llama cada vez que dibuja la página.
function Lectura.poner(ui, settings)
    local self = setmetatable({ ui = ui, settings = settings, inicio = os.time() }, Lectura)
    ui.view:registerViewModule("kozy_lectura", self)
    return self
end

function Lectura:empezarSesion()
    self.inicio = os.time()
end

-- Al conectarse, desconectarse o enchufarlo: solo la franja de arriba.
function Lectura:actualizarEstado()
    if not self.u or not self:visible() then return end
    UIManager:setDirty(self.ui.dialog, "ui", Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = self:px(62) })
end

-- Si Bookends está dibujando lo suyo, las dos barras se pisarían.
function Lectura:ocupada()
    local otro = self.ui.bookends
    return otro ~= nil and otro.enabled ~= false
end

function Lectura:visible()
    return self.settings:nilOrTrue("lectura") and self.ui.rolling ~= nil and not self:ocupada()
end

function Lectura:px(n)
    return math.max(1, math.floor(n * self.u + 0.5))
end

function Lectura:texto(texto, w)
    return TextWidget:new{
        text = texto, face = Font:getFace("cfont", self:px(LETRA) * 1000 / Screen:scaleBySize(1000)),
        padding = 0, max_width = w,
    }
end

-- Tres textos en una línea; el del centro se acorta si no cabe entre los otros.
function Lectura:linea(bb, x, y, izquierda, centro, derecha)
    local margen, hueco = self:px(20), self:px(24)
    local a, c = self:texto(izquierda), self:texto(derecha)
    local wa, wc = a:getSize().w, c:getSize().w
    a:paintTo(bb, x + margen, y)
    c:paintTo(bb, x + self.ancho - margen - wc, y)
    local desde, hasta = margen + wa + hueco, self.ancho - margen - wc - hueco
    if centro ~= "" and hasta > desde then
        local b = self:texto(centro, hasta - desde)
        local w = b:getSize().w
        -- En el centro de la pantalla, salvo que choque con los de los lados.
        local bx = math.max(desde, math.min(math.floor((self.ancho - w) / 2), hasta - w))
        b:paintTo(bb, x + bx, y)
        b:free()
    end
    a:free()
    c:free()
end

function Lectura:barra(bb, x, y, w, h, parte)
    local leido = math.floor(w * math.max(0, math.min(parte, 1)) + 0.5)
    bb:paintRect(x, y, w, h, POR_LEER)
    bb:paintRect(x, y, leido, h, LEIDO)
    return leido
end

-- La batería y, solo si hay conexión, el Wi-Fi a su lado.
function Lectura:estado()
    local wifi = Device:hasWifiToggle() and NetworkMgr:isWifiOn() and NetworkMgr:isConnected()
    wifi = wifi and WIFI .. "  " or ""
    if not Device:hasBattery() then return wifi end
    local powerd = Device:getPowerDevice()
    local carga = powerd:getCapacity()
    return wifi .. powerd:getBatterySymbol(powerd:isCharged(), powerd:isCharging(), carga) .. " " .. carga .. "%"
end

function Lectura:arriba(bb, x, y, pagina)
    local toc = self.ui.toc
    local minutos = math.floor((os.time() - self.inicio) / 60)
    local hora = datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock"))
    self:linea(bb, x, y + self:px(10),
        string.format("%s | %02d:%02d min.", hora, math.floor(minutos / 60), minutos % 60),
        toc:getTocTitleByPage(pagina), self:estado())
    -- La línea de debajo se va llenando con el capítulo.
    local total = toc:getChapterPageCount(pagina) or 1
    self:barra(bb, x, y + self:px(54), self.ancho, self:px(6), (toc:getChapterPagesDone(pagina) or 0) / math.max(1, total - 1))
end

function Lectura:abajo(bb, x, y, pagina, paginas)
    local margen, grueso = self:px(8), self:px(8)
    local w = self.ancho - 2 * margen
    local by = y + self.alto - self:px(62)
    local leido = self:barra(bb, x + margen, by, w, grueso, pagina / paginas)
    -- Una marca donde empieza cada capítulo de primer nivel.
    local ancho, asoma = self:px(3), self:px(4)
    for _, p in ipairs(self.ui.toc:getTocTicks(1) or {}) do
        local tx = math.min(math.floor(w * (p - 1) / paginas + 0.5), w - ancho)
        local en_leido = tx + ancho <= leido
        if en_leido then
            bb:paintRect(x + margen + tx, by, ancho, grueso, BLANCO)
        else
            bb:paintRect(x + margen + tx, by - asoma, ancho, grueso + asoma, NEGRO)
        end
    end
    local quedan = self.ui.toc:getChapterPagesLeft(pagina, true) or paginas - pagina
    self:linea(bb, x, by + self:px(18),
        quedan == 1 and "1 página restante" or quedan .. " páginas restantes",
        pagina .. " de " .. paginas, math.floor(100 * pagina / paginas) .. "%")
end

function Lectura:paintTo(bb, x, y)
    if not self:visible() then return end
    local pagina, paginas = self.ui:getCurrentPage(), self.ui.document:getPageCount()
    if not pagina or not paginas or paginas < 1 then return end
    self.ancho, self.alto = Screen:getWidth(), Screen:getHeight()
    self.u = math.min(self.ancho, self.alto) / 1072
    -- Cada mitad se aparta si KOReader tiene ahí su propia barra.
    if self.ui.document.configurable.status_line ~= 0 or self.ui.view.view_mode ~= "page" then
        self:arriba(bb, x, y, pagina)
    end
    if not self.ui.view.footer_visible then self:abajo(bb, x, y, pagina, paginas) end
end

return Lectura
