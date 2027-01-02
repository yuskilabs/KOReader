--[[ La pantalla. Se compone una vez, se dibuja y espera: no hay nada en marcha. ]]

local Blitbuffer = require("ffi/blitbuffer")
local BookList = require("ui/widget/booklist")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Geom = require("ui/geometry")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")

local Atajos = require("kozy.atajos")
local Cola = require("kozy.cola")
local Datos = require("kozy.datos")
local Lienzo = require("kozy.lienzo")
local Portadas = require("kozy.portadas")
local Lomo = require("kozy.lomo")
local Rejilla = require("kozy.rejilla")
local Sagas = require("kozy.sagas")

local Pantalla = Lienzo:extend{
    name = "kozy",
    covers_fullscreen = true,
}
local MAX_EXPLORAR = 60
local explorados = {} -- libros terminados cuya carpeta ya se ha mirado
local NEGRO, GRIS, CLARO = Lienzo.NEGRO, Lienzo.GRIS, Lienzo.CLARO

function Pantalla:init()
    local inicio = time.now()
    self:preparar()
    self:reenviar()
    self.fichas = {}
    self:consultar()
    self:componer()
    logger.info(string.format("KOzy: pantalla lista en %d ms", time.to_ms(time.now() - inicio)))
    self:pedirPortadas()
end

-- Consulta de datos -----------------------------------------------------------

function Pantalla:consultar()
    local cola = Rejilla.cola(self.settings)
    self.medidas = {
        margen = self:px(56),
        actual_w = self:px(384), actual_h = self:px(576),
        cola_n = cola.columnas, cola_w = self:px(cola.w), cola_h = self:px(cola.h), cola_baja = self:px(cola.baja),
    }
    local m = self.medidas
    self.actual = Datos.actual()
    self.stats = Datos.estadisticas(self.actual)
    if self.actual then self:ficha(self.actual.file, m.actual_w, m.actual_h) end
    local saga
    if self.actual then
        local ficha = self.fichas[self.actual.file]
        saga = { file = self.actual.file, serie = ficha.serie, serie_num = ficha.serie_num,
            terminado = Datos.terminado(self.actual.estado, self.actual.avance) }
    end
    self.cola, self.elegidos = Cola.montar(self.settings, saga)
    local sigue = false
    for _, item in ipairs(self.cola) do
        self:ficha(item.file, m.cola_w, m.cola_h)
        sigue = sigue or item.file == self.elegido
    end
    if sigue then self:cargarElegido() else self.elegido = nil end
end

-- La portada grande del libro de la cola que has tocado. Si aún no está hecha,
-- se amplía la pequeña.
function Pantalla:cargarElegido()
    local m, pequena = self.medidas, self.fichas[self.elegido]
    local ficha = Portadas.leer(self.elegido, m.actual_w, m.actual_h)
    if not ficha then
        ficha = {}
        for k, v in pairs(pequena) do ficha[k] = v end
        ficha.bb = nil
        if pequena.bb then
            local f = m.actual_w / m.cola_w
            ficha.bb = pequena.bb:scale(math.floor(pequena.bb:getWidth() * f), math.floor(pequena.bb:getHeight() * f))
        end
    else
        Lomo.poner(ficha, self.settings)
    end
    ficha.file = self.elegido
    self.grande = ficha
end

function Pantalla:soltarElegido()
    if self.grande and self.grande.bb then self.grande.bb:free() end
    self.grande = nil
end

-- Dos toques para abrir uno de la cola: el primero enseña arriba su información.
function Pantalla:elegir(file)
    local antes = self.elegido
    self:vaciar()
    self:soltarElegido()
    self.elegido = file
    if file then self:cargarElegido() end
    self:componer()
    local m = self.medidas
    UIManager:setDirty(self, "ui", Geom:new{ x = 0, y = self:px(112), w = self.ancho, h = m.actual_h })
    for _, suyo in pairs{ antes, file } do
        if self.fichas[suyo] and self.fichas[suyo].region then UIManager:setDirty(self, "ui", self.fichas[suyo].region) end
    end
end

-- Tocar donde no hay nada devuelve arriba el libro actual.
function Pantalla:onTocar(arg, ges)
    if Lienzo.onTocar(self, arg, ges) then return true end
    if not self.elegido or ges.pos.y < self:px(100) then return false end
    self:elegir(nil)
    return true
end

function Pantalla:ficha(file, w, h)
    local ficha = self.fichas[file]
    if not ficha then
        ficha = Portadas.leer(file, w, h) or Portadas.provisional(file)
        ficha.file, ficha.w, ficha.h = file, w, h
        Lomo.poner(ficha, self.settings)
        if not ficha.provisional then Sagas.apuntar(file, ficha.serie, ficha.serie_num) end
        self.fichas[file] = ficha
    end
    return ficha
end

function Pantalla:pedirPortadas()
    local pedidos, fichas = {}, self.fichas
    local function pedir(file)
        local ficha = self.fichas[file]
        if ficha.provisional then pedidos[#pedidos + 1] = { file = file, w = ficha.w, h = ficha.h } end
    end
    if self.actual then pedir(self.actual.file) end
    for _, item in ipairs(self.cola) do pedir(item.file) end
    -- La del actual a pantalla completa, para cuando lo abras.
    local completas = self.settings:nilOrTrue("portada_al_abrir")
    local function pedirCompleta(file)
        if completas then
            pedidos[#pedidos + 1] = { file = file, w = self.ancho, h = self.alto, completa = true, grande = true }
        end
    end
    if self.actual then pedirCompleta(self.actual.file) end
    -- Y las grandes de la cola, para cuando toques una.
    for _, item in ipairs(self.cola) do
        pedidos[#pedidos + 1] = { file = item.file, w = self.medidas.actual_w, h = self.medidas.actual_h, grande = true }
        pedirCompleta(item.file)
    end
    Portadas.preparar(pedidos, function(pedido)
        if self.cerrada or self.fichas ~= fichas or not fichas[pedido.file] then return end
        if pedido.grande then -- si es la que estás viendo ampliada, se cambia por la buena
            if not pedido.completa and pedido.file == self.elegido then self:elegir(pedido.file) end
            return
        end
        self.fichas[pedido.file] = nil
        local ficha = self:ficha(pedido.file, pedido.w, pedido.h)
        if ficha.provisional then return end
        if self.actual and self.actual.file == pedido.file and ficha.serie then
            -- Ahora se sabe la saga: la cola puede cambiar.
            self:recargar()
        elseif pedido.file == self.elegido then
            self:elegir(pedido.file)
        else
            self:componer()
            UIManager:setDirty(self, "ui", ficha.region)
        end
    end, function() return not self.cerrada and self.fichas == fichas end)
    self:buscarSaga()
end

-- Al terminar un libro, si no se sabe cuál sigue en su saga, se mira una vez
-- dentro de los otros libros de su carpeta.
function Pantalla:buscarSaga()
    local libro = self.actual
    if not libro or explorados[libro.file] or not self.settings:nilOrTrue("completar")
            or not Datos.terminado(libro.estado, libro.avance) then return end
    local ficha = self.fichas[libro.file]
    if ficha.provisional then return end
    explorados[libro.file] = true
    if not ficha.serie or not ficha.serie_num then return end
    local dir = libro.file:match("^(.*)/")
    local _, primero = Sagas.siguientes(ficha.serie, ficha.serie_num, dir)
    if primero and primero <= ficha.serie_num + 1 then return end
    local files = Sagas.desconocidos(Sagas.libros(dir))
    if #files == 0 or #files > MAX_EXPLORAR then return end
    local m = self.medidas
    Portadas.aprender(files, m.cola_w, m.cola_h, function() return not self.cerrada end, function()
        if Sagas.siguientes(ficha.serie, ficha.serie_num, dir)[1] then self:recargar() end
    end)
end

-- Composición -----------------------------------------------------------------

function Pantalla:componer()
    self:vaciar()
    self.zona_libro = nil
    self:cabecera(self:px(34))
    self:libroActual(self:px(112))
    self:ritmo(self:px(723))
    self:siguientes(self:px(921))
    self:barra(self:px(1322))
    -- La última, para que «Empezar» quede por encima.
    if self.zona_libro then self:zona(unpack(self.zona_libro)) end
end

function Pantalla:cabecera(y)
    local m = self.medidas.margen
    self.texto_fecha = Datos.fecha()
    self:poner(self:texto{ self.texto_fecha, n = 28, color = GRIS }, m, y)
    if Device:hasBattery() then
        local carga, dibujo = self:bateria()
        local widget = self:texto{ carga .. " %", n = 28, color = GRIS }
        local lado = self:px(44)
        local x = self.ancho - m - lado
        self:poner(self:icono(dibujo, lado), x, y - self:px(2))
        self:poner(widget, x - self:px(10) - widget:getSize().w, y)
    end
end

function Pantalla:bateria()
    local powerd = Device:getPowerDevice()
    local carga = powerd:getCapacity()
    if powerd:isCharging() then return carga, "bateria_carga" end
    return carga, carga > 65 and "bateria_llena" or carga > 25 and "bateria_media" or "bateria_baja"
end

function Pantalla:libroActual(y)
    local m = self.medidas
    local libro = self.actual
    if self.elegido then return self:libroElegido(y) end
    if not libro then
        self:poner(TextBoxWidget:new{
            text = "Aún no has abierto ningún libro.\nElige el primero en la biblioteca.",
            face = self:letra("cfont", 38), width = self.ancho - 2 * m.margen, alignment = "center",
        }, m.margen, y + self:px(180))
        return
    end
    local ficha = self.fichas[libro.file]
    self:portada(ficha, m.margen, y, m.actual_w, m.actual_h, 32)
    ficha.region = Geom:new{ x = 0, y = y, w = self.ancho, h = m.actual_h }
    local x, ty, w = self:rotulos(ficha, y)

    self:zonaLibro(ficha, y)
    if Datos.terminado(libro.estado, libro.avance) then
        self:libroTerminado(libro, x, y + m.actual_h, w)
        return
    end

    -- El avance se apoya en el borde inferior de la portada.
    local fondo = y + m.actual_h
    local avance = math.min(math.max(libro.avance, 0), 1)
    local detalle, prevision
    if libro.paginas and libro.paginas > 0 then
        local pagina = math.floor(avance * libro.paginas + 0.5)
        local quedan = libro.paginas - pagina
        detalle = quedan == 1 and "Queda 1 página" or "Quedan " .. quedan .. " páginas"
        if libro.ritmo and quedan > 0 then
            detalle = detalle .. ", unos " .. Datos.tiempo(quedan * libro.ritmo)
            prevision = self.stats and Datos.fin(quedan * libro.ritmo, self.stats.total)
        end
    end
    if prevision then
        local widget = self:texto{ prevision, n = 28, w = w, color = GRIS }
        fondo = fondo - widget:getSize().h
        self:poner(widget, x, fondo)
        fondo = fondo - self:px(4)
    end
    if detalle then
        local widget = self:texto{ detalle, n = 28, w = w }
        fondo = fondo - widget:getSize().h
        self:poner(widget, x, fondo)
        fondo = fondo - self:px(18)
    end
    local grueso = self:px(12)
    fondo = fondo - grueso
    self:caja(x, fondo, w, grueso, CLARO)
    self:caja(x, fondo, w * avance, grueso, NEGRO)
    local cifra = self:texto{ math.floor(avance * 100) .. " %", letra = "tfont", n = 64, negrita = true }
    fondo = fondo - self:px(10) - cifra:getSize().h
    self:poner(cifra, x, fondo)
    if libro.leido and libro.leido >= 60 then
        local leido = self:texto{ Datos.tiempo(libro.leido) .. " leyendo", n = 28, color = GRIS }
        self:poner(leido, self.ancho - m.margen - leido:getSize().w,
            fondo + cifra:getBaseline() - leido:getBaseline())
    end
    self:sinopsis(ficha, x, ty, w, fondo)
end

-- Título, autor y saga, a la derecha de la portada. Devuelve dónde sigue el texto.
function Pantalla:rotulos(ficha, y)
    local m = self.medidas
    self:etiquetaSaga(ficha, self.settings, m.margen, y, m.actual_w)
    local x = m.margen + m.actual_w + self:px(44)
    local w = self.ancho - m.margen - x
    local ty = y
    local titulo = TextBoxWidget:new{
        text = ficha.titulo, face = self:letra("tfont", 48), bold = true, width = w,
        height = self:px(190), height_adjust = true, height_overflow_show_ellipsis = true, line_height = 0.15,
    }
    ty = ty + self:poner(titulo, x, ty).h + self:px(14)
    if ficha.autor then
        ty = ty + self:poner(self:texto{ ficha.autor, n = 32, w = w }, x, ty).h + self:px(6)
    end
    if ficha.serie then
        local serie = ficha.serie
        if ficha.serie_num then serie = serie .. " · " .. string.format("%g", ficha.serie_num) end
        ty = ty + self:poner(self:texto{ serie, n = 28, w = w, color = GRIS }, x, ty).h + self:px(6)
    end
    return x, ty + self:px(8), w
end

-- La sinopsis, hasta donde quepa antes de `fondo`. Al tocarla se lee entera.
function Pantalla:sinopsis(ficha, x, ty, w, fondo)
    local h = fondo - ty - self:px(12)
    if not ficha.sinopsis or h < self:px(62) then return end
    local alto = self:poner(self:parrafo{ ficha.sinopsis, n = 25, w = w, h = h, linea = 0.22, color = GRIS }, x, ty).h
    self:zona(x, ty, w, alto, function() self:verSinopsis(ficha) end)
end

-- El de la cola que has tocado, en el sitio del actual.
function Pantalla:libroElegido(y)
    local m, ficha = self.medidas, self.grande
    self:portada(ficha, m.margen, y, m.actual_w, m.actual_h, 32)
    local x, ty, w = self:rotulos(ficha, y)
    local aviso = self:texto{ "Toca otra vez para abrirlo", n = 28, negrita = true, w = w }
    local fondo = y + m.actual_h - aviso:getSize().h
    self:poner(aviso, x, fondo)
    local estado = self:texto{ Datos.resumen(self.elegido), n = 28, w = w }
    fondo = fondo - self:px(6) - estado:getSize().h
    self:poner(estado, x, fondo)
    self:sinopsis(ficha, x, ty, w, fondo)
    self.zona_libro = { m.margen, y, self.ancho - 2 * m.margen, m.actual_h, function() self:abrir(ficha.file) end,
        function()
            for i, item in ipairs(self.cola) do
                if item.file == ficha.file then return self:menuCola(item, i, self.fichas[ficha.file]) end
            end
        end }
end

function Pantalla:zonaLibro(ficha, y)
    local m = self.medidas
    self.zona_libro = { m.margen, y, self.ancho - 2 * m.margen, m.actual_h,
        function() self:abrir(ficha.file) end,
        function() self:menuActual(ficha) end }
end

-- Libro acabado: lo que te ha llevado y el primero de la cola, listo para empezar.
function Pantalla:libroTerminado(libro, x, fondo, w)
    local siguiente = self.cola[1]
    if siguiente then
        local h = self:px(76)
        fondo = fondo - h
        self:caja(x, fondo, w, h, NEGRO, true)
        local texto = self:texto{ "Empezar", n = 30, negrita = true }
        local tam = texto:getSize()
        self:poner(texto, x + (w - tam.w) / 2, fondo + (h - tam.h) / 2)
        self:zona(x, fondo, w, h, function() self:abrir(siguiente.file) end,
            function() self:menuCola(siguiente, 1, self.fichas[siguiente.file]) end, true)
        local titulo = self:parrafo{ self.fichas[siguiente.file].titulo, n = 32, negrita = true, w = w, h = self:px(84), linea = 0.1 }
        fondo = fondo - self:px(16) - titulo:getSize().h
        self:poner(titulo, x, fondo)
        local rotulo = self:texto{ "Ahora toca", n = 28, color = GRIS }
        fondo = fondo - self:px(4) - rotulo:getSize().h
        self:poner(rotulo, x, fondo)
        fondo = fondo - self:px(18)
        self:caja(x, fondo, w, math.max(1, self:px(2)), CLARO)
        fondo = fondo - self:px(16)
    end
    local lado = self:px(44)
    local texto = "Terminado"
    if libro.leido and libro.leido >= 60 then texto = texto .. " en " .. Datos.tiempo(libro.leido) end
    self:poner(self:icono("hecho", lado), x, fondo - lado)
    local widget = self:texto{ texto, n = 30, w = w - lado - self:px(14) }
    self:poner(widget, x + lado + self:px(14), fondo - lado + (lado - widget:getSize().h) / 2)
end

function Pantalla:ritmo(y)
    local m = self.medidas.margen
    self:caja(m, y, self.ancho - 2 * m, math.max(1, self:px(2)), CLARO)
    local stats = self.stats
    if not stats then
        self:poner(self:texto{ "Las estadísticas de lectura de KOReader están desactivadas.", n = 28, color = GRIS },
            m, y + self:px(70))
        return
    end
    y = y + self:px(28)
    local hoy = stats.semana[7]
    local cifras = {
        { Datos.tiempo(hoy), "hoy" },
        { Datos.tiempo(stats.total), "en 7 días" },
        { stats.racha == 1 and "1 día" or stats.racha .. " días", "de racha" },
    }
    local x, columna = m, self:px(218)
    for i, cifra in ipairs(cifras) do
        local alto = self:poner(self:texto{ cifra[1], letra = "tfont", n = 36, negrita = true, w = columna - self:px(12) },
            x, y + self:px(14)).h
        self:poner(self:texto{ cifra[2], n = 26, color = GRIS }, x, y + self:px(22) + alto)
        x = x + columna
    end
    -- Los siete últimos días; hoy, en negro.
    local maximo = math.max(unpack(stats.semana))
    local ancho, hueco, alto = self:px(28), self:px(13), self:px(84)
    x = self.ancho - m - 7 * ancho - 6 * hueco
    for i, segundos in ipairs(stats.semana) do
        local h = maximo > 0 and math.floor(alto * segundos / maximo) or 0
        if segundos > 0 then h = math.max(h, self:px(6)) else h = math.max(2, self:px(3)) end
        self:caja(x, y + alto - h, ancho, h, i == 7 and NEGRO or Blitbuffer.COLOR_DARK_GRAY)
        local letra = self:texto{ Datos.letra(7 - i), n = 22, color = i == 7 and NEGRO or GRIS, negrita = i == 7 }
        self:poner(letra, x + (ancho - letra:getSize().w) / 2, y + alto + self:px(8))
        x = x + ancho + hueco
    end
end

function Pantalla:siguientes(y)
    local m = self.medidas
    self:poner(self:texto{ "A continuación", n = 28, color = GRIS }, m.margen, y - self:px(26))
    y = y + self:px(30) + m.cola_baja
    local x0, hueco = Rejilla.repartir(self.ancho, m.margen, m.cola_n, m.cola_w, self:px(130))
    for i = 1, m.cola_n do
        local x = math.floor(x0 + (i - 1) * (m.cola_w + hueco))
        local item = self.cola[i]
        if item then
            local ficha = self.fichas[item.file]
            local cx, cy, cw, ch = self:portada(ficha, x, y, m.cola_w, m.cola_h, 26)
            self:etiquetaSaga(ficha, self.settings, cx, cy, m.cola_w)
            local elegido = item.file == self.elegido
            if elegido then self:recuadro(cx, cy, cw, ch, nil, NEGRO, self:px(6)) end
            ficha.region = Geom:new{ x = x, y = y, w = m.cola_w, h = m.cola_h }
            self:zona(x, y, m.cola_w, m.cola_h,
                function() if elegido then self:abrir(item.file) else self:elegir(item.file) end end,
                function() self:menuCola(item, i, ficha) end)
        else
            self:caja(x, y, m.cola_w, m.cola_h, CLARO, true)
            local lado = self:px(56)
            self:poner(self:icono("anadir", lado), x + (m.cola_w - lado) / 2, y + (m.cola_h - lado) / 2)
            self:zona(x, y, m.cola_w, m.cola_h, function() self:elegirLibro() end)
        end
    end
end

-- «Biblioteca», siempre la primera, y los atajos.
function Pantalla:barra(y)
    local lista = Atajos.leer(self.plugin)
    local m = self:px(24)
    local w = (self.ancho - 2 * m) / (Atajos.total + 1)
    local lado = self:px(52)
    self.estado = self:leerEstado()
    local function boton(nombre, dibujo, x)
        self:poner(self:icono(dibujo, lado), x + (w - lado) / 2, y + self:px(12))
        local texto = self:texto{ nombre, n = 24, w = w - self:px(12) }
        self:poner(texto, x + (w - texto:getSize().w) / 2, y + self:px(74))
    end
    boton("Biblioteca", "biblioteca", m)
    self:zona(0, y, m + w, self.alto - y, function() self.plugin:showLibrary() end, nil, true)
    for i = 1, Atajos.total do
        local x = m + i * w
        local nombre, dibujo = Atajos.aspecto(lista[i])
        if nombre then boton(nombre, dibujo, x) end
        self:zona(x, y, w, self.alto - y,
            nombre and function() Atajos.ejecutar(lista[i]) end or function() Atajos.elegirAccion(self.plugin, i) end,
            function() Atajos.editar(self.plugin, i) end, nombre ~= nil)
    end
end

function Pantalla:abrir(file)
    if require("libs/libkoreader-lfs").attributes(file, "mode") ~= "file" then
        self:recargar()
        return
    end
    self.plugin:openBook(file)
end

function Pantalla:verFicha(file)
    local doc_settings = BookList.hasBookBeenOpened(file) and BookList.getDocSettings(file) or file
    self.ui.bookinfo:show(doc_settings)
end

-- Lo mismo que ofrece la biblioteca al mantener pulsado un libro: información,
-- reiniciar, lo que añada Metadatos y Portadas, y el menú entero de KOReader.
function Pantalla:filasLibro(file, cerrar)
    local util_fm = require("apps/filemanager/filemanagerutil")
    local filas = { {
        { text = "Información", callback = function() cerrar() self:verFicha(file) end },
        util_fm.genResetSettingsButton(file, function() cerrar() self:recargar() end),
    } }
    local extra = self.ui.file_dialog_added_buttons
    for id, i in pairs(extra and extra.index or {}) do
        if id:match("^metadatayportadas") then
            for _, boton in ipairs(extra[i](file, true) or {}) do
                local hacer = boton.callback
                boton.callback = function()
                    cerrar()
                    hacer()
                end
                filas[2] = filas[2] or {}
                table.insert(filas[2], boton)
            end
        end
    end
    filas[#filas + 1] = { { text = "Más opciones…", callback = function()
        cerrar()
        self.ui.file_chooser:showFileDialog({ path = file, is_file = true, text = file:match("([^/]+)$") })
    end } }
    return filas
end

function Pantalla:menuActual(ficha)
    local dialog
    local function cerrar() UIManager:close(dialog) end
    local filas = self:filasLibro(ficha.file, cerrar)
    table.insert(filas, 1, { { text = "Seguir leyendo", callback = function() cerrar() self:abrir(ficha.file) end } })
    dialog = ButtonDialog:new{ title = ficha.titulo, title_align = "center", buttons = filas }
    UIManager:show(dialog)
end

function Pantalla:menuCola(item, i, ficha)
    local dialog
    local function boton(text, callback)
        return { text = text, callback = function() UIManager:close(dialog) callback() end }
    end
    local filas = { { boton("Abrir", function() self:abrir(item.file) end),
        boton("Poner otro libro aquí", function() self:elegirLibro(i) end) } }
    if item.elegido then
        filas[#filas + 1] = {
            boton("Quitar de la cola", function() Cola.quitar(self.settings, item.file) self:recargar() end),
            boton("Ordenar la cola", function() self:ordenar() end),
        }
    else
        filas[#filas + 1] = {
            boton("Dejar en la cola", function() Cola.anadir(self.settings, item.file) self:recargar() end),
            boton("No sugerir más", function() Cola.descartar(self.settings, item.file) self:recargar() end),
        }
    end
    local mover = {}
    if i > 1 then mover[1] = boton("◀ Leer antes", function() self:mover(i, i - 1) end) end
    if i < #self.cola then mover[#mover + 1] = boton("Leer después ▶", function() self:mover(i, i + 1) end) end
    if mover[1] then table.insert(filas, 2, mover) end
    filas[#filas + 1] = {} -- separador
    for _, fila in ipairs(self:filasLibro(item.file, function() UIManager:close(dialog) end)) do
        filas[#filas + 1] = fila
    end
    dialog = ButtonDialog:new{
        title = item.elegido and ficha.titulo or ficha.titulo .. "\n(sugerencia)", title_align = "center",
        buttons = filas,
    }
    UIManager:show(dialog)
end

-- Al mover uno, los que hay hasta ese sitio dejan de ser sugerencias.
function Pantalla:mover(i, j)
    local files = {}
    for k, item in ipairs(self.cola) do
        if item.elegido or k <= math.max(i, j) then files[k] = item.file end
    end
    files[i], files[j] = files[j], files[i]
    for k, file in ipairs(files) do Cola.anadir(self.settings, file, k) end
    self:recargar()
end

function Pantalla:elegirLibro(i)
    UIManager:show(require("ui/widget/pathchooser"):new{
        select_directory = false,
        path = self.plugin:raiz(),
        file_filter = function(name) return require("document/documentregistry"):hasProvider(name) end,
        onConfirm = function(file)
            Cola.anadir(self.settings, file, i)
            self:recargar()
        end,
    })
end

function Pantalla:ordenar()
    local items = {}
    for _, file in ipairs(Cola.elegidos(self.settings)) do
        local ficha = self.fichas[file] or Portadas.provisional(file)
        items[#items + 1] = { text = ficha.titulo, file = file }
    end
    UIManager:show(require("ui/widget/sortwidget"):new{
        title = "Ordenar la cola", item_table = items,
        callback = function()
            local cola = {}
            for _, item in ipairs(items) do cola[#cola + 1] = item.file end
            Cola.guardar(self.settings, cola)
            self:recargar()
        end,
    })
end

-- Puesta al día y cierre ------------------------------------------------------

function Pantalla:recargar()
    if self.cerrada then return end
    self:vaciar()
    self:soltarPortadas()
    self:consultar()
    self:componer()
    UIManager:setDirty(self, "ui")
    self:pedirPortadas()
end

-- Los dibujos que dependen del Wi-Fi, la luz, el modo noche y la batería.
function Pantalla:leerEstado()
    local partes = {}
    for i, atajo in ipairs(Atajos.leer(self.plugin)) do
        local _, dibujo = Atajos.aspecto(atajo)
        partes[i] = dibujo or ""
    end
    if Device:hasBattery() then partes[#partes + 1] = select(2, self:bateria()) end
    return table.concat(partes, "|")
end

-- KOReader avisa de cada cambio: solo se redibuja si cambia algún dibujo.
function Pantalla:actualizarEstado()
    if self.cerrada or self.estado == self:leerEstado() then return end
    self:componer()
    UIManager:setDirty(self, "ui", Geom:new{ x = 0, y = 0, w = self.ancho, h = self:px(100) })
    UIManager:setDirty(self, "ui", Geom:new{ x = 0, y = self:px(1318), w = self.ancho, h = self.alto - self:px(1318) })
end

-- Al despertar solo pueden haber cambiado la fecha y la batería.
function Pantalla:onDespertar()
    if self.texto_fecha ~= Datos.fecha() then
        self:recargar()
    else
        self:componer()
        UIManager:setDirty(self, "ui")
    end
end

function Pantalla:soltarPortadas()
    for _, ficha in pairs(self.fichas) do
        if ficha.bb then ficha.bb:free() end
    end
    self.fichas = {}
    self:soltarElegido()
end

-- El inicio no se cierra: debajo solo está el explorador.
function Pantalla:onClose() return true end

function Pantalla:onCloseWidget()
    self.cerrada = true
    Sagas.guardar()
    self:vaciar()
    self:soltarPortadas()
    if self.plugin.pantalla == self then self.plugin.pantalla = nil end
    UIManager:setDirty(nil, "ui")
end

return Pantalla
