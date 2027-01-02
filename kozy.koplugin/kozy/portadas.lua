--[[ Carátulas y título de los pocos libros que se ven.

La primera vez se sacan del libro en un proceso aparte: la pantalla no espera,
la memoria se devuelve entera al acabar y un libro dañado no cuelga KOReader.
Se guardan ya reducidas y en gris, así que después solo hay que leerlas. ]]

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local md5 = require("ffi/sha2").md5
local util = require("util")
local zstd = require("ffi/zstd")

local Sagas = require("kozy.sagas")

local Portadas = {}

local DIR = DataStorage:getDataDir() .. "/cache/kozy"
local MAX_GUARDADAS = 4000 -- unos 30 MB
local CAMPOS = { "titulo", "autor", "serie", "serie_num", "sinopsis" }
local FORMATO = 2 -- al cambiar lo que se guarda
local MAX_SINOPSIS = 6000
local MAX_COMPLETAS = 20 -- las de pantalla completa pesan más: menos de 1 MB cada una

-- El tamaño mayor en el que se ha visto cada libro, por si no hay otra al abrirlo.
local vistas = {}

local function fecha(path)
    return path and lfs.attributes(path, "modification") or 0
end

-- Cambia si cambia el libro, su portada o sus datos personalizados.
local function clave(file, w, h, completa)
    return DIR .. "/" .. (completa and "c-" or "") .. md5(table.concat({
        file, fecha(file), fecha(DocSettings:findCustomCoverFile(file)),
        fecha(DocSettings:findCustomMetadataFile(file)), w, h, FORMATO, completa and "recortada" }, "|"))
end

local function escribir(path, datos, bb)
    local out = assert(io.open(path .. ".tmp", "wb"))
    for _, campo in ipairs(CAMPOS) do
        -- Una línea por campo; los párrafos de la sinopsis se marcan para no perderlos.
        out:write((tostring(datos[campo] or ""):gsub("[\r\n]+", campo == "sinopsis" and "\31" or " ")), "\n")
    end
    if bb then
        local ptr, size = zstd.zstd_compress(ffi.cast("const void *", bb.data), bb.stride * bb.h)
        out:write(bb.w, " ", bb.h, " ", tonumber(bb.stride), "\n", ffi.string(ptr, size))
        ffi.C.free(ptr)
    else
        out:write("0 0 0\n")
    end
    out:close()
    os.rename(path .. ".tmp", path)
end

-- Devuelve la ficha { titulo, autor, serie, serie_num, sinopsis, bb } o nil si aún no está.
function Portadas.leer(file, w, h, completa)
    local input = io.open(clave(file, w, h, completa), "rb")
    if not input then return nil end
    local ficha = {}
    for _, campo in ipairs(CAMPOS) do
        local valor = input:read("*l")
        if valor and valor ~= "" then ficha[campo] = valor end
    end
    ficha.serie_num = tonumber(ficha.serie_num)
    if ficha.sinopsis then ficha.sinopsis = ficha.sinopsis:gsub("\31", "\n") end
    local ancho, alto, stride = (input:read("*l") or ""):match("^(%d+) (%d+) (%d+)$")
    ancho, alto, stride = tonumber(ancho), tonumber(alto), tonumber(stride)
    if ancho and ancho > 0 then
        local blob = input:read("*a")
        local ok, ptr, size = pcall(zstd.zstd_uncompress_ctx, ffi.cast("const void *", blob), #blob)
        if ok and tonumber(size) == stride * alto then
            ficha.bb = Blitbuffer.new(ancho, alto, Blitbuffer.TYPE_BB8, ptr, stride)
            ficha.bb:setAllocated(1)
        elseif ok then
            ffi.C.free(ptr)
        end
    end
    input:close()
    if ancho ~= 0 and not ficha.bb then -- a medio guardar: se hace otra vez
        os.remove(clave(file, w, h, completa))
        return nil
    end
    if ficha.bb and not completa and (not vistas[file] or vistas[file].w < w) then vistas[file] = { w = w, h = h } end
    return ficha
end

-- Llena w × h sin bordes ni deformarla: lo que sobra se recorta a partes iguales.
local function llenar(portada, w, h)
    local pw, ph = portada:getWidth(), portada:getHeight()
    local f = math.max(w / pw, h / ph)
    local ancho, alto = math.max(w, math.floor(pw * f + 0.5)), math.max(h, math.floor(ph * f + 0.5))
    local grande = require("ui/renderimage"):scaleBlitBuffer(portada, ancho, alto, false)
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    bb:blitFrom(grande, 0, 0, math.floor((ancho - w) / 2), math.floor((alto - h) / 2), w, h)
    if grande ~= portada then grande:free() end
    return bb
end

-- La portada a pantalla completa. Si aún no está hecha, se amplía la que se haya visto.
-- Si no tiene, nil y el título.
function Portadas.completa(file, w, h)
    local ficha = Portadas.leer(file, w, h, true)
    if ficha and ficha.bb then return ficha.bb end
    local vista = vistas[file]
    ficha = vista and Portadas.leer(file, vista.w, vista.h)
    if not ficha or not ficha.bb then return nil, (ficha or Portadas.provisional(file)).titulo end
    local bb = llenar(ficha.bb, w, h)
    ficha.bb:free()
    return bb
end

-- Lo que se puede decir de un libro antes de abrirlo.
function Portadas.provisional(file)
    return { titulo = file:match("([^/]+)%.[^.]+$") or file, provisional = true }
end

-- Dentro del proceso aparte. El último libro se guarda abierto, por si hace
-- falta su portada en otro tamaño.
local abierto = {}
local function abrir(file)
    if abierto.file == file then return abierto.datos, abierto.portada end
    if abierto.portada then abierto.portada:free() end
    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    local datos = {}
    local ok, props = pcall(BookInfo.getDocProps, { ui = {} }, file)
    if ok and props then
        datos.titulo = props.display_title
        datos.autor = props.authors
        datos.serie = props.series
        datos.serie_num = props.series_index
        if props.description then
            local texto = util.htmlToPlainTextIfHtml(props.description):gsub("[\t\31]", "")
            if #texto > MAX_SINOPSIS then texto = util.fixUtf8(texto:sub(1, MAX_SINOPSIS), "") .. "…" end
            datos.sinopsis = texto
        end
    end
    datos.titulo = datos.titulo or Portadas.provisional(file).titulo
    local bien, portada = pcall(BookInfo.getCoverImage, BookInfo, nil, file)
    abierto = { file = file, datos = datos, portada = bien and portada or nil }
    return abierto.datos, abierto.portada
end

local function extraer(file, w, h, completa)
    local destino = clave(file, w, h, completa)
    local datos, portada = abrir(file)
    local bb
    if portada and completa then
        bb = llenar(portada, w, h)
    elseif portada then
        local pw, ph = portada:getWidth(), portada:getHeight()
        -- Casi todas encajan en el hueco; las muy distintas conservan su forma.
        local forma = (pw / ph) / (w / h)
        if forma < 0.88 or forma > 1.14 then
            local f = math.min(w / pw, h / ph)
            w, h = math.floor(pw * f + 0.5), math.floor(ph * f + 0.5)
        end
        local reducida = require("ui/renderimage"):scaleBlitBuffer(portada, w, h, false)
        bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
        bb:blitFrom(reducida, 0, 0, 0, 0, w, h)
        if reducida ~= portada then reducida:free() end
    end
    escribir(destino, datos, bb)
end

local function quitarViejas(viejas, max)
    if #viejas < max then return end
    for _, vieja in ipairs(viejas) do vieja[2] = fecha(vieja[1]) end
    table.sort(viejas, function(a, b) return a[2] > b[2] end)
    for i = max, #viejas do os.remove(viejas[i][1]) end
end

local function podar(en_uso)
    local viejas, completas = {}, {}
    for name in lfs.dir(DIR) do
        local path = DIR .. "/" .. name
        if name:sub(1, 1) ~= "." and not en_uso[path] then
            local lista = name:sub(1, 2) == "c-" and completas or viejas
            lista[#lista + 1] = { path }
        end
    end
    quitarViejas(viejas, MAX_GUARDADAS)
    quitarViejas(completas, MAX_COMPLETAS)
end

local trabajando = false
local en_marcha -- { pid, vigente } del proceso aparte

-- Corta lo que se estuviera preparando para una pantalla que ya no se ve.
function Portadas.soltar()
    if en_marcha and not en_marcha.vigente() then ffiUtil.terminateSubProcess(en_marcha.pid) end
end

--[[ Prepara las que faltan, una detrás de otra, y avisa con `lista(pedido)`.
pedidos: { { file =, w =, h =, completa = }, ... }. `vigente()` dice si aún hacen falta. ]]
function Portadas.preparar(pedidos, lista, vigente)
    if #pedidos == 0 or not vigente() then return end
    if trabajando then -- la tanda anterior está acabando
        UIManager:scheduleIn(0.3, Portadas.preparar, pedidos, lista, vigente)
        return
    end
    util.makePath(DIR)
    local pendientes = {}
    for _, p in ipairs(pedidos) do
        if lfs.attributes(clave(p.file, p.w, p.h, p.completa), "mode") then
            lista(p) -- la dejó hecha la tanda anterior
        else
            pendientes[#pendientes + 1] = p
        end
    end
    if #pendientes == 0 or not vigente() then return end
    trabajando = true

    local function lanzar()
        local pid = ffiUtil.runInSubProcess(function()
            pcall(function() -- sin tocar la caché de los libros que lees
                require("document/credocument"):engineInit().initCache("", 1024 * 1024 * 32)
            end)
            for _, p in ipairs(pendientes) do extraer(p.file, p.w, p.h, p.completa) end
        end)
        if not pid then
            trabajando = false
            return
        end
        en_marcha = { pid = pid, vigente = vigente }
        local function hecha(p) return lfs.attributes(clave(p.file, p.w, p.h, p.completa), "mode") end
        local function mirar()
            local acabado = ffiUtil.isSubProcessDone(pid)
            if acabado then en_marcha = nil end
            while pendientes[1] and hecha(pendientes[1]) do lista(table.remove(pendientes, 1)) end
            if not vigente() then -- ya se está viendo otra cosa: se deja a medias
                if acabado then
                    trabajando = false
                    return
                end
                ffiUtil.terminateSubProcess(pid)
            end
            if not acabado then
                UIManager:scheduleIn(0.3, mirar)
            elseif pendientes[1] then
                -- Ese libro ha hecho caer el proceso: se apunta sin portada y se sigue.
                local p = pendientes[1]
                logger.warn("KOzy: no se ha podido sacar la portada de", p.file)
                if pcall(escribir, clave(p.file, p.w, p.h, p.completa), Portadas.provisional(p.file)) then
                    lanzar()
                else
                    trabajando = false
                end
            else
                trabajando = false
                local en_uso = {}
                for _, p in ipairs(pedidos) do en_uso[clave(p.file, p.w, p.h, p.completa)] = true end
                podar(en_uso)
            end
        end
        UIManager:scheduleIn(0.3, mirar)
    end
    lanzar()
end

-- De una lista de pedidos, los que aún no están hechos.
function Portadas.faltan(pedidos)
    local salida = {}
    for _, p in ipairs(pedidos) do
        if not lfs.attributes(clave(p.file, p.w, p.h), "mode") then salida[#salida + 1] = p end
    end
    return salida
end

-- Mira dentro de esos libros para saber su saga y llama a `hecho()` al acabar.
-- De paso deja hechas sus portadas, del tamaño que usan la cola y la biblioteca.
function Portadas.aprender(files, w, h, vigente, hecho)
    local pedidos, quedan = {}, #files
    for i, file in ipairs(files) do pedidos[i] = { file = file, w = w, h = h } end
    if quedan == 0 then return hecho() end
    Portadas.preparar(pedidos, function(p)
        local ficha = Portadas.leer(p.file, w, h)
        if ficha then
            Sagas.apuntar(p.file, ficha.serie, ficha.serie_num)
            if ficha.bb then ficha.bb:free() end
        end
        quedan = quedan - 1
        if quedan == 0 then
            Sagas.guardar()
            if vigente() then hecho() end
        end
    end, vigente)
end

return Portadas
