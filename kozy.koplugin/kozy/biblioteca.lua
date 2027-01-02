--[[ La biblioteca: carpetas y libros con su nombre debajo, página a página.

Solo se leen la carpeta en la que estás y las portadas de la página que ves. ]]

local Blitbuffer = require("ffi/blitbuffer")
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
local Letras = require("kozy.letras")
local Lienzo = require("kozy.lienzo")
local Lomo = require("kozy.lomo")
local Panel = require("kozy.panel")
local Portadas = require("kozy.portadas")
local Rejilla = require("kozy.rejilla")
local Sagas = require("kozy.sagas")

local MAX_ULTIMOS = 60
local SOMBRA_OSCURA, SOMBRA_CLARA = Blitbuffer.Color8(0x8C), Blitbuffer.Color8(0xCF)
local ORDENES = {
    { "nombre", "Por nombre", "nombre" },
    { "saga", "Por saga y número", "ordenar" },
    { "ultimos", "Últimos añadidos", "historial" },
}

local FILTROS = {
    { "carpetas", "Autores", "carpeta" }, -- tus carpetas, tal como están
    { "sagas", "Sagas", "colecciones" },
    { "medias", "A medias", "marcador" },
    { "todos", "Todos", "biblioteca" },
    { "nuevo", "Sin empezar", "libro" },
    { "terminado", "Terminados", "hecho" },
}
-- Se olvida al reiniciar, para que nunca parezca que faltan libros.
local filtro = FILTROS[1]

local Biblioteca = Lienzo:extend{
    name = "kozy_biblioteca",
    covers_fullscreen = true,
    ASPECTO = { -- ajuste, nombre y dibujo; todos puestos mientras no los quites
        { "etiqueta_saga", "Número en la saga", "marcador" },
        { "etiqueta_libros", "Libros de la carpeta", "carpeta" },
        { "lomo", "Lomo", "libro" },
    },
}

function Biblioteca:init()
    self:preparar()
    self.ges_events.Deslizar = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    if Device:hasKeys() then -- los botones físicos pasan página, como al leer
        self.key_events.Siguiente = { { Device.input.group.PgFwd }, event = "PasarPagina", args = 1 }
        self.key_events.Anterior = { { Device.input.group.PgBack }, event = "PasarPagina", args = -1 }
    end
    self:reenviar()
    self.rejilla = Rejilla.biblioteca(self.plugin.settings)
    self.fichas = {}
    self.raiz = ffiUtil.realpath(self.raiz)
    -- Donde la dejaste, si esa carpeta sigue ahí.
    local sitio = self.plugin.settings:readSetting("sitio")
    if sitio and (sitio.ruta == self.raiz or sitio.ruta:sub(1, #self.raiz + 1) == self.raiz .. "/")
            and lfs.attributes(sitio.ruta, "mode") == "directory" then
        self:entrar(sitio.ruta, nil, sitio.pagina)
    else
        self:entrar(self.raiz)
    end
end

local function visible(name)
    return name:sub(1, 1) ~= "." and not name:match("%.sdr$")
end

local function ordenar(lista)
    table.sort(lista, Letras.antes)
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

--[[ Cuántos libros hay en una carpeta, con sus subcarpetas, y cuál es el primero.
Solo se leen los nombres: lo que tiene extensión de libro se da por libro. Si no
hace falta la cuenta, basta con encontrar el primero. ]]
local function asomarse(ruta, contar, nivel)
    nivel = nivel or 1
    local ok, iter, obj = pcall(lfs.dir, ruta)
    if not ok or nivel > 8 then return 0 end
    local n, primero, carpetas = 0, nil, {}
    for name in iter, obj do
        if visible(name) then
            if DocumentRegistry:hasProvider(name) then
                n = n + 1
                local libro = { nombre = name }
                if not primero or Letras.antes(libro, primero) then primero = libro end
            elseif lfs.attributes(ruta .. "/" .. name, "mode") == "directory" then
                carpetas[#carpetas + 1] = { nombre = name }
            end
        end
    end
    primero = primero and ruta .. "/" .. primero.nombre
    if primero and not contar then return n, primero end
    for _, sub in ipairs(ordenar(carpetas)) do
        local suyos, suyo = asomarse(ruta .. "/" .. sub.nombre, contar, nivel + 1)
        n = n + suyos
        primero = primero or suyo
        if primero and not contar then break end
    end
    return n, primero
end

function Biblioteca:entrar(ruta, desde, pagina)
    self.ruta = ruta
    self.orden_libros = self.plugin.settings:readSetting("orden") or "nombre"
    if self.orden_libros == "ultimos" or filtro[1] ~= "carpetas" then
        -- Sin carpetas: todos los de dentro que cumplan el filtro, lo nuevo primero.
        self.items = {}
        local vale = { carpetas = true, sagas = true, todos = true }
        for _, libro in ipairs(Cola.ultimos(ruta)) do
            if filtro[1] == "carpetas" and #self.items >= MAX_ULTIMOS then break end
            if vale[filtro[1]] or Datos.lectura(libro[1]) == filtro[1] then
                self.items[#self.items + 1] = { path = libro[1], nombre = libro[1]:match("([^/]+)$") }
            end
        end
        if filtro[1] == "sagas" then
            self:ponerSagas()
        elseif self.orden_libros == "saga" then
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
    self.pagina = math.max(1, math.min(pagina or 1, math.ceil(#self.items / (self.rejilla.columnas * self.rejilla.filas))))
    for i, item in ipairs(self.items) do -- al subir, vuelve a la página donde estabas
        if desde and (item.path or item.nombre) == desde then self.pagina = math.ceil(i / (self.rejilla.columnas * self.rejilla.filas)) end
    end
    self:mostrar()
end

-- Las sagas, como si fueran carpetas; o los libros de la que has abierto, por su número.
function Biblioteca:ponerSagas()
    local grupos = Sagas.agrupar(self.items)
    for _, grupo in ipairs(grupos) do
        if grupo.nombre == self.saga then
            self.items = Sagas.ordenar(grupo.libros)
            return
        end
    end
    self.saga = nil
    self.items = grupos
    for _, grupo in ipairs(grupos) do
        grupo.carpeta = true
        Sagas.ordenar(grupo.libros)
    end
    if self.orden_libros ~= "ultimos" then ordenar(self.items) end
end

function Biblioteca:abrirSaga(nombre)
    self.saga = nombre
    self:entrar(self.ruta)
end

function Biblioteca:mostrar()
    self.tocado = nil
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
    if not nueva or (self.orden_libros ~= "saga" and filtro[1] ~= "sagas") then return false end
    self:recargar()
    return true
end

function Biblioteca:ficha(file, w, h)
    local id = file .. "|" .. w
    local ficha = self.fichas[id]
    if not ficha then
        ficha = Portadas.leer(file, w, h) or Portadas.provisional(file)
        ficha.file, ficha.w, ficha.h = file, w, h
        Lomo.poner(ficha, self.plugin.settings)
        if not ficha.provisional and Sagas.apuntar(file, ficha.serie, ficha.serie_num) then self.saga_nueva = true end
        self.fichas[id] = ficha
        self.orden[#self.orden + 1] = ficha
    end
    return ficha
end

function Biblioteca:componer()
    self.sitio_tocado, self.sitio_ficha, self.ficha_tocada = nil, nil, nil
    local m = self:px(56)
    local y = self:px(30)
    local en_raiz = self.ruta == self.raiz and not self.saga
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
    local nombre = en_raiz and "Biblioteca" or self.saga or self.ruta:match("([^/]+)$")
    if self.marcados then
        nombre = "Elige libros para la cola"
    elseif filtro ~= FILTROS[1] and not self.saga then
        nombre = nombre .. ": " .. filtro[2]:lower()
    end
    local titulo = self:texto{ nombre, letra = "tfont", n = 42, negrita = true, w = self.ancho - m - x }
    self:poner(titulo, x, y + (lado - titulo:getSize().h) / 2)

    local r = self.rejilla
    local w, h = self:px(r.w), self:px(r.h)
    local x0, hueco = Rejilla.repartir(self.ancho, m, r.columnas, w, self:px(130))
    local por_pagina = self.rejilla.columnas * self.rejilla.filas
    self.paginas = math.max(1, math.ceil(#self.items / por_pagina))
    for i = 1, por_pagina do
        local item = self.items[(self.pagina - 1) * por_pagina + i]
        if not item then break end
        local cx = math.floor(x0 + ((i - 1) % r.columnas) * (w + hueco))
        local cy = self:px(116) + math.floor((i - 1) / r.columnas) * self:px(r.paso)
        if item.carpeta then
            self:carpeta(item, cx, cy, w, h)
        else
            self:libro(item, cx, cy, w, h)
        end
    end
    if #self.items == 0 then
        local aviso = filtro[1] == "carpetas" and "Esta carpeta está vacía."
            or filtro[1] == "sagas" and "Aún no se conoce ninguna saga. Se buscan con «Preparar todas las portadas», en el menú de KOzy." or "Aquí no hay ninguno."
        self:poner(self:parrafo{ aviso, n = 32, color = self.GRIS, w = self.ancho - 2 * m }, m, self:px(160))
    end
    self:pie(self:px(1362))
    if self.tocado then self:fichaTocada() end
end

-- Dos toques para abrir un libro: el primero lo marca y enseña su ficha.
function Biblioteca:tocar(file)
    local cambios = {}
    local function apuntar()
        cambios[#cambios + 1] = self.sitio_tocado
        cambios[#cambios + 1] = self.sitio_ficha
    end
    apuntar()
    self.tocado = file
    self:vaciar()
    self:componer()
    apuntar()
    for _, sitio in ipairs(cambios) do UIManager:setDirty(self, "ui", sitio) end
    if not file or not self.plugin.settings:nilOrTrue("portada_al_abrir") then return end
    -- Mientras lees su ficha, se prepara la portada que saldrá al abrirlo.
    local function vigente() return not self.cerrada and self.tocado == file end
    UIManager:scheduleIn(0.3, Portadas.preparar,
        { { file = file, w = self.ancho, h = self.alto, completa = true } }, function() end, vigente)
end

-- La ficha va abajo o, si ahí taparía el libro, arriba.
function Biblioteca:fichaTocada()
    local ficha, libro = self.ficha_tocada, self.sitio_tocado
    if not ficha then return end
    local m, borde = self:px(40), self:px(30)
    local x, w = m + borde, self.ancho - 2 * m - 2 * borde
    local linea = { ficha.autor or "" }
    if ficha.serie then linea[2] = ficha.serie .. (ficha.serie_num and string.format(" %g", ficha.serie_num) or "") end
    local titulo = self:texto{ ficha.titulo, letra = "tfont", n = 38, negrita = true, w = w }
    local autor = self:texto{ table.concat(linea, linea[1] ~= "" and " · " or ""), n = 27, w = w }
    local sinopsis = ficha.sinopsis
        and self:parrafo{ ficha.sinopsis, n = 25, w = w, h = self:px(128), linea = 0.22, color = self.GRIS }
    local hueco = self:px(12)
    local alto_sinopsis = sinopsis and sinopsis:getSize().h + hueco or 0
    local h = 2 * self:px(24) + titulo:getSize().h + autor:getSize().h + hueco + alto_sinopsis + self:px(40)
    local y = self.alto - h - self:px(124)
    if libro.y + libro.h > y then y = self:px(112) end
    self.sitio_ficha = Geom:new{ x = m, y = y, w = self.ancho - 2 * m, h = h }
    self:recuadro(m, y, self.ancho - 2 * m, h, self.BLANCO, self.NEGRO)
    local zonas = { { m, y, self.ancho - 2 * m, h, function() self.plugin:openBook(self.tocado) end } }
    local ty = y + self:px(24)
    ty = ty + self:poner(titulo, x, ty).h
    ty = ty + self:poner(autor, x, ty).h + hueco
    if sinopsis then
        self:poner(sinopsis, x, ty)
        table.insert(zonas, 1, { m, ty, self.ancho - 2 * m, alto_sinopsis, function() self:verSinopsis(ficha) end })
    end
    local pie = y + h - self:px(24) - self:px(34)
    self:poner(self:texto{ Datos.resumen(self.tocado), n = 26 }, x, pie)
    local aviso = self:texto{ "Toca otra vez para abrirlo", n = 26, negrita = true }
    self:poner(aviso, x + w - aviso:getSize().w, pie)
    -- Por delante de lo que tapa.
    for i, zona in ipairs(zonas) do
        self:zona(unpack(zona))
        table.insert(self.zonas, i, table.remove(self.zonas))
    end
end

-- Tocar donde no hay nada quita la marca.
function Biblioteca:onTocar(arg, ges)
    if Lienzo.onTocar(self, arg, ges) then return true end
    if not self.tocado or ges.pos.y < self:px(100) then return false end
    self:tocar(nil)
    return true
end

function Biblioteca:nombre(texto, x, y, w, negrita, h)
    self:poner(self:parrafo{ texto, n = w < self:px(150) and 21 or 24, negrita = negrita, w = w, h = self:px(h), centro = true, linea = 0.05 }, x, y)
end

function Biblioteca:libro(item, x, y, w, h)
    local ficha = self:ficha(item.path, w, h)
    local puesto = self.marcados and util.arrayContains(self.marcados, item.path)
    local cx, cy, cw, ch = self:portada(ficha, x, y, w, h, 24, function(...)
        self:lectura(item.path, ...)
        if puesto then self:numero(puesto, ...) end
    end)
    if puesto then self:recuadro(cx, cy, cw, ch, nil, self.NEGRO, self:px(6)) end
    if not puesto then self:etiquetaSaga(ficha, self.plugin.settings, cx, cy, w) end
    local tocado = self.tocado == item.path
    if tocado then
        self:recuadro(cx, cy, cw, ch, nil, self.NEGRO, self:px(6))
        self.sitio_tocado = Geom:new{ x = x, y = y, w = w, h = h }
        self.ficha_tocada = ficha
    end
    self:nombre(ficha.titulo, x, y + h + self:px(6), w, false, 66)
    self:zona(x, y, w, h + self:px(72),
        function()
            if self.marcados then
                self:marcar(item.path)
            elseif tocado then
                self.plugin:openBook(item.path)
            else
                self:tocar(item.path)
            end
        end,
        function() self.ui.file_chooser:showFileDialog({ path = item.path, is_file = true, text = item.nombre }) end)
end

-- El puesto que tendrá entre los que estás eligiendo.
function Biblioteca:numero(n, x, y)
    local lado = self:px(72)
    self:franja(x, y, lado, lado, self.NEGRO)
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
        self:franja(x, y + h - grueso, w, grueso, self.GRIS)
        self:franja(x + margen, y + h - grueso + margen, w - 2 * margen, grueso - 2 * margen, self.BLANCO)
        self:franja(x + margen, y + h - grueso + margen, math.max(margen, (w - 2 * margen) * math.min(avance, 1)),
            grueso - 2 * margen, self.NEGRO)
    end
end

-- La portada de una carpeta deja sitio a las dos sombras de detrás.
local function tallaCarpeta(px, w, h)
    return w - 2 * px(12), h - 2 * px(12)
end

-- Todas las portadas que se pueden llegar a ver: { { file =, w =, h =, saga = }, ... }
-- seguidas las de un mismo libro. `saga` marca la que sirve para apuntar su saga.
function Biblioteca.portadas(raiz, settings)
    local px = Lienzo.medida
    local r = Rejilla.biblioteca(settings)
    local w, h = px(r.w), px(r.h)
    local cw, ch = tallaCarpeta(px, w, h)
    local archivos, tallas = {}, {}
    local function pedir(file, pw, ph)
        if not tallas[file] then
            tallas[file] = {}
            archivos[#archivos + 1] = { path = file, nombre = file:match("([^/]+)$") }
        end
        tallas[file][pw .. "x" .. ph] = { file = file, w = pw, h = ph, saga = pw == w }
    end
    local function recorrer(ruta)
        local carpetas, libros = listar(ruta)
        for _, libro in ipairs(libros) do pedir(libro.path, w, h) end
        for _, carpeta in ipairs(carpetas) do
            local _, primero = asomarse(carpeta.path)
            if primero then pedir(primero, cw, ch) end
            recorrer(carpeta.path)
        end
    end
    recorrer(ffiUtil.realpath(raiz))
    for _, grupo in ipairs(Sagas.agrupar(archivos)) do
        pedir(Sagas.ordenar(grupo.libros)[1].path, cw, ch)
    end
    local pedidos = {}
    for _, libro in ipairs(archivos) do
        for _, p in pairs(tallas[libro.path]) do pedidos[#pedidos + 1] = p end
    end
    return pedidos
end

-- La portada de su primer libro, con dos sombras detrás. Una saga se ve igual.
function Biblioteca:carpeta(item, x, y, w, h)
    local con_numero = self.plugin.settings:nilOrTrue("etiqueta_libros")
    if not item.mirada then
        item.mirada = true
        if item.libros then
            item.n, item.primero = #item.libros, item.libros[1].path
        else
            item.n, item.primero = asomarse(item.path, con_numero)
        end
    end
    local pw, ph = tallaCarpeta(Lienzo.medida, w, h)
    local cx, cy, cw, ch
    if item.primero then
        cx, cy, cw, ch = self:portada(self:ficha(item.primero, pw, ph), x, y, pw, ph, 20)
    else
        cx, cy, cw, ch = x, y, pw, ph
        self:recuadro(cx, cy, cw, ch, self.BLANCO)
        local lado = self:px(72)
        self:poner(self:icono("carpeta", lado), cx + (cw - lado) / 2, cy + (ch - lado) / 2)
    end
    local d = self:px(12)
    self:caja(cx + 2 * d, cy + 2 * d, cw, ch, SOMBRA_CLARA)
    self:caja(cx + d, cy + d, cw, ch, SOMBRA_OSCURA)
    if con_numero and item.n > 0 then
        local f = self:escala(w)
        local lado, aire = self:px(50 * f), self:px(7 * f)
        self:etiqueta("etiqueta_libros", item.n, cx + cw - lado - aire, cy + aire, lado, lado, lado)
    end
    self:nombre(item.nombre, x, y + h + self:px(6), w, true, 66)
    self:zona(x, y, w, h + self:px(72),
        function()
            if item.libros then self:abrirSaga(item.nombre) else self:entrar(item.path) end
        end,
        not item.libros and function()
            self.ui.file_chooser:showFileDialog({ path = item.path, text = item.nombre .. "/" })
        end)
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
    items[#items + 1] = { icono = "rejilla", texto = "Columnas y filas", tocar = function() self:elegirRejilla() end }
    items[#items + 1] = { icono = "dibujo", texto = "Etiquetas y lomo", tocar = function() self:elegirAspecto() end }
    Panel.abrir{ titulo = "Ordenar la biblioteca", columnas = 3, items = items }
end

-- Se queda abierto, para ver cómo van quedando las portadas de detrás.
function Biblioteca:elegirAspecto()
    local settings, items = self.plugin.settings, {}
    for i, a in ipairs(Biblioteca.ASPECTO) do
        items[i] = { icono = a[3], texto = a[2], actual = settings:nilOrTrue(a[1]), tocar = function()
            self:cambiarAspecto(a[1])
            self:elegirAspecto()
        end }
    end
    Panel.abrir{ titulo = "Qué llevan las portadas", columnas = 3, items = items }
end

function Biblioteca:cambiarAspecto(ajuste)
    local settings = self.plugin.settings
    settings:saveSetting(ajuste, not settings:nilOrTrue(ajuste))
    settings:flush()
    for _, item in ipairs(self.items) do item.mirada = nil end
    self:mostrar()
end

function Biblioteca:elegirRejilla()
    Rejilla.elegirBiblioteca(self.plugin.settings, function() self:cambiarRejilla() end)
end

-- Sigue a la vista el primer libro de la página en la que estabas.
function Biblioteca:cambiarRejilla()
    local primero = (self.pagina - 1) * self.rejilla.columnas * self.rejilla.filas + 1
    self.rejilla = Rejilla.biblioteca(self.plugin.settings)
    self:entrar(self.ruta, nil, math.ceil(primero / (self.rejilla.columnas * self.rejilla.filas)))
end

function Biblioteca:elegirFiltro()
    local items = {}
    for i, f in ipairs(FILTROS) do
        items[i] = { icono = f[3], texto = f[2], actual = f == filtro, tocar = function()
            local repetido = f == filtro and not self.saga
            filtro, self.saga = f, nil
            -- Cada vista es de la carpeta en la que estás. Si ya la tenías, de toda la biblioteca.
            self:entrar(repetido and self.ruta ~= self.raiz and self.raiz or self.ruta)
            if f[1] == "sagas" and #self.items == 0 and self.ruta ~= self.raiz then self:entrar(self.raiz) end
        end }
    end
    Panel.abrir{ titulo = "Qué ver", columnas = 3, items = items }
end

-- Elegir varios libros para la cola ---------------------------------------------

function Biblioteca:elegir(si)
    self.marcados, self.tocado = si and {} or nil, nil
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
        { filtro == FILTROS[1] and "filtro" or "filtro_si", self.elegirFiltro },
        { "elegir", function() self:elegir(true) end },
    }
    local paso = self:px(92)
    for i, mando in ipairs(mandos) do
        local x = m + (i - 1) * paso
        self:poner(self:icono(mando[1], lado), x, y)
        self:zona(x - self:px(22), y - self:px(16), paso, self.alto, function() mando[2](self) end)
    end
end

-- Saltar a otra página: por letra o, si el orden no es alfabético, por número.
function Biblioteca:elegirPagina()
    local por_pagina = self.rejilla.columnas * self.rejilla.filas
    local items, vistas = {}, {}
    local function anadir(letra, pagina, actual)
        items[#items + 1] = { letra = letra, nombre = letra, actual = actual, tocar = function() self:pasar(pagina - self.pagina) end }
    end
    if self.orden_libros ~= "ultimos" then
        for i, item in ipairs(self.items) do
            local letra = Letras.inicial(not item.carpeta and item.serie or item.nombre)
            if not vistas[letra] then
                vistas[letra] = true
                local pagina = math.ceil(i / por_pagina)
                anadir(letra, pagina, pagina == self.pagina)
            end
        end
    end
    table.sort(items, Letras.antes) -- las carpetas van antes que los libros sueltos
    local titulo = "Ir a la letra"
    if #items < 2 then
        titulo, items = "Ir a la página", {}
        local paso = math.ceil(self.paginas / 28)
        for p = 1, self.paginas, paso do
            anadir(tostring(p), p, self.pagina >= p and self.pagina < p + paso)
        end
    end
    Panel.abrir{ titulo = titulo, columnas = 7, items = items }
end

function Biblioteca:pie(y)
    local lado = self:px(48)
    self:mandos(y)
    if self.paginas < 2 then return end
    local texto = self:texto{ self.pagina .. " de " .. self.paginas, n = 28 }
    local tam = texto:getSize()
    local cx = self.ancho / 2
    self:poner(texto, cx - tam.w / 2, y + (lado - tam.h) / 2)
    self:zona(cx - self:px(60), y - self:px(16), self:px(120), self.alto, function() self:elegirPagina() end)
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
    if self.saga then
        local desde = self.saga
        self.saga = nil
        return self:entrar(self.ruta, desde)
    end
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
    if lfs.attributes(self.ruta, "mode") ~= "directory" then self.ruta = self.raiz end
    self:entrar(self.ruta, nil, self.pagina)
end

function Biblioteca:soltarPortadas()
    for _, ficha in pairs(self.fichas) do
        if ficha.bb then ficha.bb:free() end
    end
    self.fichas, self.orden = {}, {}
end

-- Cerrarla es volver al inicio. Si KOReader está saliendo, ya no habrá a dónde.
function Biblioteca:onClose()
    UIManager:nextTick(function()
        if self.plugin.biblioteca ~= self then return end
        if self.marcados then self:elegir(false) else self.plugin:showHome() end
    end)
    return true
end

function Biblioteca:onCloseWidget()
    self.cerrada = true
    Sagas.guardar()
    local settings = self.plugin.settings
    local sitio = settings:readSetting("sitio") or {}
    if sitio.ruta ~= self.ruta or sitio.pagina ~= self.pagina then
        settings:saveSetting("sitio", { ruta = self.ruta, pagina = self.pagina })
        settings:flush()
    end
    self:vaciar()
    self:soltarPortadas()
    if self.plugin.biblioteca == self then self.plugin.biblioteca = nil end
    UIManager:setDirty(nil, "ui")
end

return Biblioteca
