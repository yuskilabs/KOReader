--[[ La biblioteca: carpetas y libros con su nombre debajo, página a página.

Solo se leen la carpeta en la que estás y las portadas de la página que ves. ]]

local Device = require("device")
local DocumentRegistry = require("document/documentregistry")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Cola = require("kozy.cola")
local Datos = require("kozy.datos")
local Lienzo = require("kozy.lienzo")
local Panel = require("kozy.panel")
local Portadas = require("kozy.portadas")
local Sagas = require("kozy.sagas")

local COLUMNAS, FILAS = 4, 3
local MAX_ULTIMOS = 60
local ORDENES = {
    { "nombre", "Por nombre", "nombre" },
    { "saga", "Por saga y número", "ordenar" },
    { "ultimos", "Últimos añadidos", "historial" },
}

local FILTROS = {
    { "todos", "Todos", "biblioteca" },
    { "nuevo", "Sin empezar", "libro" },
    { "medias", "A medias", "marcador" },
    { "terminado", "Terminados", "hecho" },
}
-- Se olvida al reiniciar, para que nunca parezca que faltan libros.
local filtro = FILTROS[1]

local Biblioteca = Lienzo:extend{
    name = "kozy_biblioteca",
    covers_fullscreen = true,
}

function Biblioteca:init()
    self:preparar()
    self.ges_events.Deslizar = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    if Device:hasKeys() then -- los botones físicos pasan página, como al leer
        self.key_events.Siguiente = { { Device.input.group.PgFwd }, event = "PasarPagina", args = 1 }
        self.key_events.Anterior = { { Device.input.group.PgBack }, event = "PasarPagina", args = -1 }
    end
    self:reenviar()
    self.fichas = {}
    self.raiz = ffiUtil.realpath(self.raiz)
    self:entrar(self.ruta or self.raiz)
end

local function visible(name)
    return name:sub(1, 1) ~= "." and not name:match("%.sdr$")
end

local function ordenar(lista)
    table.sort(lista, function(a, b) return ffiUtil.strcoll(a.nombre, b.nombre) end)
    return lista
end

local function listar(ruta)
    local carpetas, libros = {}, {}
    local ok, iter, obj = pcall(lfs.dir, ruta)
    if ok then
        for name in iter, obj do
            if visible(name) then
                local path = ruta .. "/" .. name
                local modo = lfs.attributes(path, "mode")
                if modo == "directory" then
                    carpetas[#carpetas + 1] = { path = path, nombre = name, carpeta = true }
                elseif modo == "file" and DocumentRegistry:hasProvider(name) then
                    libros[#libros + 1] = { path = path, nombre = name }
                end
            end
        end
    end
    return ordenar(carpetas), ordenar(libros)
end

-- Los cuatro primeros libros de una carpeta, entrando en las sagas si hace falta.
local function asomarse(carpeta)
    if carpeta.muestra then return end
    local carpetas, libros = listar(carpeta.path)
    carpeta.muestra = {}
    local function tomar(lista)
        for _, libro in ipairs(lista) do
            if #carpeta.muestra >= 4 then return end
            carpeta.muestra[#carpeta.muestra + 1] = libro.path
        end
    end
    tomar(libros)
    for _, sub in ipairs(carpetas) do
        if #carpeta.muestra >= 4 then break end
        local _, dentro = listar(sub.path)
        tomar(dentro)
    end
end

function Biblioteca:entrar(ruta, desde)
    self.ruta = ruta
    self.orden_libros = self.plugin.settings:readSetting("orden") or "nombre"
    if self.orden_libros == "ultimos" or filtro[1] ~= "todos" then
        -- Sin carpetas: todos los de dentro que cumplan el filtro, lo nuevo primero.
        self.items = {}
        for _, libro in ipairs(Cola.ultimos(ruta)) do
            if filtro[1] == "todos" and #self.items >= MAX_ULTIMOS then break end
            if filtro[1] == "todos" or Datos.lectura(libro[1]) == filtro[1] then
                self.items[#self.items + 1] = { path = libro[1], nombre = libro[1]:match("([^/]+)$") }
            end
        end
        if self.orden_libros == "saga" then
            Sagas.ordenar(self.items)
        elseif self.orden_libros == "nombre" then
            ordenar(self.items)
        end
    else
        local carpetas, libros = listar(ruta)
        if self.orden_libros == "saga" then Sagas.ordenar(libros) end
        self.items = carpetas
        for _, libro in ipairs(libros) do self.items[#self.items + 1] = libro end
    end
    self.pagina = 1
    for i, item in ipairs(self.items) do -- al subir, vuelve a la página donde estabas
        if item.path == desde then self.pagina = math.ceil(i / (COLUMNAS * FILAS)) end
    end
    self:mostrar()
end

function Biblioteca:mostrar()
    self:vaciar()
    self:soltarPortadas()
    self:componer()
    if self:recolocar() then return end
    UIManager:setDirty(self, "ui")
    self:pedir()
end

-- Al saber la saga de un libro que no la tenía apuntada, su sitio puede cambiar.
function Biblioteca:recolocar()
    local nueva = self.saga_nueva
    self.saga_nueva = nil
    if not nueva or self.orden_libros ~= "saga" then return false end
    self:recargar()
    return true
end

function Biblioteca:ficha(file, w, h)
    local id = file .. "|" .. w
    local ficha = self.fichas[id]
    if not ficha then
        ficha = Portadas.leer(file, w, h) or Portadas.provisional(file)
        ficha.file, ficha.w, ficha.h = file, w, h
        if not ficha.provisional and Sagas.apuntar(file, ficha.serie, ficha.serie_num) then self.saga_nueva = true end
        self.fichas[id] = ficha
        self.orden[#self.orden + 1] = ficha
    end
    return ficha
end

function Biblioteca:componer()
    local m = self:px(56)
    local y = self:px(30)
    local en_raiz = self.ruta == self.raiz
    local lado = self:px(56)
    -- Los mandos, a la izquierda y abajo: arriba a la derecha falla el táctil del Voyage.
    self:poner(self:icono(self.marcados and "cerrar" or "casa", lado), m, y)
    self:zona(0, 0, m + lado + self:px(20), self:px(110), function()
        if self.marcados then self:elegir(false) else self.plugin:showHome() end
    end)
    local x = m + lado + self:px(36)
    if not en_raiz then
        self:poner(self:icono("atras", lado), x, y)
        self:zona(x - self:px(16), 0, lado + self:px(32), self:px(110), function() self:subir() end)
        x = x + lado + self:px(28)
    end
    local nombre = en_raiz and "Biblioteca" or self.ruta:match("([^/]+)$")
    if self.marcados then
        nombre = "Elige libros para la cola"
    elseif filtro[1] ~= "todos" then
        nombre = nombre .. ": " .. filtro[2]:lower()
    end
    local titulo = self:texto{ nombre, letra = "tfont", n = 42, negrita = true, w = self.ancho - m - x }
    self:poner(titulo, x, y + (lado - titulo:getSize().h) / 2)

    local w, h = self:px(219), self:px(322)
    local hueco = (self.ancho - 2 * m - COLUMNAS * w) / (COLUMNAS - 1)
    local por_pagina = COLUMNAS * FILAS
    self.paginas = math.max(1, math.ceil(#self.items / por_pagina))
    for i = 1, por_pagina do
        local item = self.items[(self.pagina - 1) * por_pagina + i]
        if not item then break end
        local cx = math.floor(m + ((i - 1) % COLUMNAS) * (w + hueco))
        local cy = self:px(116) + math.floor((i - 1) / COLUMNAS) * self:px(412)
        if item.carpeta then
            self:carpeta(item, cx, cy, w, h)
        else
            self:libro(item, cx, cy, w, h)
        end
    end
    if #self.items == 0 then
        self:poner(self:texto{ filtro[1] == "todos" and "Esta carpeta está vacía." or "Aquí no hay ninguno.", n = 32, color = self.GRIS }, m, self:px(160))
    end
    self:pie(self:px(1362))
end

function Biblioteca:nombre(texto, x, y, w, negrita, h)
    self:poner(self:parrafo{ texto, n = 24, negrita = negrita, w = w, h = self:px(h), centro = true, linea = 0.05 }, x, y)
end

function Biblioteca:libro(item, x, y, w, h)
    local ficha = self:ficha(item.path, w, h)
    self:portada(ficha, x, y, w, h, 24)
    self:lectura(item.path, x, y, w, h)
    local puesto = self.marcados and util.arrayContains(self.marcados, item.path)
    if puesto then self:numero(puesto, x, y, w, h) end
    self:nombre(ficha.titulo, x, y + h + self:px(6), w, false, 66)
    self:zona(x, y, w, h + self:px(72),
        function() if self.marcados then self:marcar(item.path) else self.plugin:openBook(item.path) end end,
        function() self.ui.file_chooser:showFileDialog({ path = item.path, is_file = true, text = item.nombre }) end)
end

-- El puesto que tendrá entre los que estás eligiendo.
function Biblioteca:numero(n, x, y, w, h)
    local lado, grueso = self:px(72), self:px(6)
    for i = 0, grueso - 1 do self:recuadro(x + i, y + i, w - 2 * i, h - 2 * i, nil, self.NEGRO) end
    self:recuadro(x, y, lado, lado, self.NEGRO)
    local texto = self:texto{ tostring(n), n = 38, negrita = true, color = self.BLANCO }
    local tam = texto:getSize()
    self:poner(texto, x + (lado - tam.w) / 2, y + (lado - tam.h) / 2)
end

-- Sobre la portada: una marca si está terminado, una barra si está empezado.
function Biblioteca:lectura(file, x, y, w, h)
    local estado, avance = Datos.lectura(file)
    if estado == "terminado" then
        local lado = self:px(52)
        self:poner(self:icono("hecho", lado), x + w - lado - self:px(8), y + h - lado - self:px(8))
    elseif estado == "medias" then
        local grueso, margen = self:px(14), self:px(2)
        self:recuadro(x, y + h - grueso, w, grueso, self.BLANCO)
        self:recuadro(x + margen, y + h - grueso + margen, math.max(margen, (w - 2 * margen) * math.min(avance, 1)),
            grueso - 2 * margen, self.NEGRO)
    end
end

-- Una portada, dos en diagonal, tres o cuatro en cuadrícula.
function Biblioteca:carpeta(item, x, y, w, h)
    asomarse(item)
    self:caja(x, y, w, h, self.FONDO)
    self:caja(x, y, w, h, self.GRIS, true)
    local n = #item.muestra
    local borde, hueco = self:px(12), self:px(9)
    local iw, ih = w - 2 * borde, h - 2 * borde
    local pw, ph = math.floor((iw - hueco) / 2), math.floor((ih - hueco) / 2)
    local sitios
    if n == 0 then
        local lado = self:px(72)
        self:poner(self:icono("carpeta", lado), x + (w - lado) / 2, y + (h - lado) / 2)
    elseif n == 1 then
        pw, ph, sitios = iw, ih, { { 0, 0 } }
    elseif n == 2 then
        pw, ph = math.floor(iw * 0.64), math.floor(ih * 0.64)
        sitios = { { 0, 0 }, { iw - pw, ih - ph } }
    else
        sitios = { { 0, 0 }, { pw + hueco, 0 }, { 0, ph + hueco }, { pw + hueco, ph + hueco } }
        if n == 3 then sitios[3] = { math.floor((iw - pw) / 2), ph + hueco } end
    end
    for i, file in ipairs(item.muestra) do
        local sx, sy = x + borde + sitios[i][1], y + borde + sitios[i][2]
        self:portada(self:ficha(file, pw, ph), sx, sy, pw, ph, n <= 2 and 20 or nil)
    end
    self:nombre(item.nombre, x, y + h + self:px(6), w, true, 66)
    self:zona(x, y, w, h + self:px(72),
        function() self:entrar(item.path) end,
        function() self.ui.file_chooser:showFileDialog({ path = item.path, text = item.nombre .. "/" }) end)
end

function Biblioteca:elegirOrden()
    local items = {}
    for i, orden in ipairs(ORDENES) do
        items[i] = { icono = orden[3], texto = orden[2], actual = orden[1] == self.orden_libros, tocar = function()
            self.plugin.settings:saveSetting("orden", orden[1])
            self.plugin.settings:flush()
            self:entrar(self.ruta)
        end }
    end
    Panel.abrir{ titulo = "Ordenar la biblioteca", columnas = 3, items = items }
end

function Biblioteca:elegirFiltro()
    local items = {}
    for i, f in ipairs(FILTROS) do
        items[i] = { icono = f[3], texto = f[2], actual = f == filtro, tocar = function()
            filtro = f
            self:entrar(self.ruta)
        end }
    end
    Panel.abrir{ titulo = "Qué libros ver", items = items }
end

-- Elegir varios libros para la cola ---------------------------------------------

function Biblioteca:elegir(si)
    self.marcados = si and {} or nil
    self:repintar()
end

function Biblioteca:marcar(file)
    local i = util.arrayContains(self.marcados, file)
    if i then
        table.remove(self.marcados, i)
    else
        self.marcados[#self.marcados + 1] = file
    end
    self:repintar()
end

-- Los libros de aquí que no estén terminados ni en la cola, cada saga en su orden.
function Biblioteca:marcarTodos()
    local libros = {}
    for _, item in ipairs(self.items) do
        if not item.carpeta then libros[#libros + 1] = { path = item.path, nombre = item.nombre } end
    end
    libros = Cola.pendientes(self.plugin.settings, libros)
    if #libros == 0 then return self.plugin:avisar("Aquí no hay libros que añadir") end
    local marcados = self.marcados
    self.plugin:ordenarLote(libros, function() return not self.cerrada and self.marcados == marcados end, function()
        for _, libro in ipairs(libros) do
            if not util.arrayContains(marcados, libro.path) then marcados[#marcados + 1] = libro.path end
        end
        self:repintar()
    end)
end

function Biblioteca:anadirMarcados()
    self.plugin:anadirLote(self.marcados)
    self:elegir(false)
end

function Biblioteca:repintar()
    self:vaciar()
    self:componer()
    UIManager:setDirty(self, "ui")
end

function Biblioteca:boton(texto, x, y, w, tocar, lleno)
    local h = self:px(72)
    self:recuadro(x, y, w, h, lleno and self.NEGRO or self.BLANCO, self.NEGRO)
    local widget = self:texto{ texto, n = 28, negrita = true, color = lleno and self.BLANCO or self.NEGRO }
    local tam = widget:getSize()
    self:poner(widget, x + (w - tam.w) / 2, y + (h - tam.h) / 2)
    self:zona(x - self:px(12), y - self:px(8), w + self:px(24), self.alto, tocar)
end

function Biblioteca:mandos(y)
    local lado, m = self:px(48), self:px(56)
    if self.marcados then
        local n = #self.marcados
        self:boton("Todos", m, y - self:px(12), self:px(190), function() self:marcarTodos() end)
        if n > 0 then
            local w = self:px(220)
            self:boton("Añadir " .. n, self.ancho - m - w, y - self:px(12), w, function() self:anadirMarcados() end, true)
        end
        return
    end
    local mandos = {
        { "ordenar", self.elegirOrden },
        { filtro[1] == "todos" and "filtro" or "filtro_si", self.elegirFiltro },
        { "elegir", function() self:elegir(true) end },
    }
    local paso = self:px(92)
    for i, mando in ipairs(mandos) do
        local x = m + (i - 1) * paso
        self:poner(self:icono(mando[1], lado), x, y)
        self:zona(x - self:px(22), y - self:px(16), paso, self.alto, function() mando[2](self) end)
    end
end

function Biblioteca:pie(y)
    local lado = self:px(48)
    self:mandos(y)
    if self.paginas < 2 then return end
    local texto = self:texto{ self.pagina .. " de " .. self.paginas, n = 28 }
    local tam = texto:getSize()
    local cx = self.ancho / 2
    self:poner(texto, cx - tam.w / 2, y + (lado - tam.h) / 2)
    if self.pagina > 1 then
        self:poner(self:icono("anterior", lado), cx - self:px(190), y)
        self:zona(cx - self:px(220), y - self:px(16), self:px(160), self.alto, function() self:pasar(-1) end)
    end
    if self.pagina < self.paginas then
        self:poner(self:icono("siguiente", lado), cx + self:px(142), y)
        self:zona(cx + self:px(60), y - self:px(16), self.marcados and self:px(170) or cx, self.alto, function() self:pasar(1) end)
    end
end

function Biblioteca:pasar(d)
    local p = self.pagina + d
    if p < 1 or p > self.paginas then return end
    self.pagina = p
    self:mostrar()
end

function Biblioteca:onPasarPagina(d)
    self:pasar(d)
    return true
end

function Biblioteca:subir()
    self:entrar(self.ruta:match("^(.*)/[^/]+$"), self.ruta)
end

function Biblioteca:onDeslizar(_, ges)
    -- Los bordes quedan para tus gestos (brillo, menú…).
    if ges.pos.y < self.alto / 8 then return false end
    if ges.direction == "west" then self:pasar(1) return true end
    if ges.direction == "east" then self:pasar(-1) return true end
    return false
end

function Biblioteca:pedir()
    local pedidos, fichas = {}, self.fichas
    for _, ficha in ipairs(self.orden) do
        if ficha.provisional then pedidos[#pedidos + 1] = { file = ficha.file, w = ficha.w, h = ficha.h } end
    end
    if #pedidos == 0 then return end
    -- Llegan de una en una, pero la pantalla se repasa como mucho una vez por segundo.
    local function repasar()
        self.repaso = nil
        if self.cerrada or self.fichas ~= fichas then return end
        if self:recolocar() then return end
        self:vaciar()
        self:componer()
        UIManager:setDirty(self, "ui")
    end
    Portadas.preparar(pedidos, function(p)
        if self.cerrada or self.fichas ~= fichas then return end
        fichas[p.file .. "|" .. p.w] = nil
        self:ficha(p.file, p.w, p.h)
        if not self.repaso then
            self.repaso = repasar
            UIManager:scheduleIn(1, repasar)
        end
    end, function() return not self.cerrada and self.fichas == fichas end)
end

-- Tras borrar, mover o cambiar algo con el menú de un libro.
function Biblioteca:recargar()
    local pagina = self.pagina
    if lfs.attributes(self.ruta, "mode") ~= "directory" then self.ruta = self.raiz end
    self:entrar(self.ruta)
    if pagina > 1 and pagina <= self.paginas then
        self.pagina = pagina
        self:mostrar()
    end
end

function Biblioteca:soltarPortadas()
    for _, ficha in pairs(self.fichas) do
        if ficha.bb then ficha.bb:free() end
    end
    self.fichas, self.orden = {}, {}
end

function Biblioteca:onCloseWidget()
    self.cerrada = true
    Sagas.guardar()
    self:vaciar()
    self:soltarPortadas()
    if self.plugin.biblioteca == self then self.plugin.biblioteca = nil end
    UIManager:setDirty(nil, "ui")
end

return Biblioteca
