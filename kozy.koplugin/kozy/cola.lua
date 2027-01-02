--[[ Los libros en cola: los que eliges tú y, si quedan huecos, sugerencias. ]]

local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Datos = require("kozy.datos")
local Rejilla = require("kozy.rejilla")
local Sagas = require("kozy.sagas")

local Cola = {
    tanda = 50, -- los que se añaden de una vez, como mucho
}

local MAX_ARCHIVOS = 5000 -- tope al recorrer la biblioteca
local recientes -- los últimos añadidos sin empezar; se buscan una vez por sesión

local function leer(settings)
    return settings:readSetting("cola") or {}
end

local function guardar(settings, cola)
    settings:saveSetting("cola", cola)
    settings:flush()
end
Cola.guardar = guardar

function Cola.elegidos(settings)
    local cola, fuera = {}, false
    for _, file in ipairs(leer(settings)) do
        if lfs.attributes(file, "mode") == "file" then cola[#cola + 1] = file else fuera = true end
    end
    return cola, fuera
end

function Cola.posicion(settings, file)
    return util.arrayContains(leer(settings), file)
end

function Cola.quitar(settings, file)
    local cola = leer(settings)
    local i = util.arrayContains(cola, file)
    if i then
        table.remove(cola, i)
        guardar(settings, cola)
    end
end

-- Al final de la cola o, con `i`, en ese sitio.
function Cola.anadir(settings, file, i)
    local cola = leer(settings)
    local antes = util.arrayContains(cola, file)
    if antes then table.remove(cola, antes) end
    table.insert(cola, math.min(i or #cola + 1, #cola + 1), file)
    guardar(settings, cola)
end

-- Al final y en ese orden; los que ya estaban se quedan donde están.
function Cola.anadirVarios(settings, files)
    local cola, n = leer(settings), 0
    for _, file in ipairs(files) do
        if not util.arrayContains(cola, file) then
            cola[#cola + 1] = file
            n = n + 1
        end
    end
    if n > 0 then guardar(settings, cola) end
    return n
end

-- De una lista de libros, los que tiene sentido poner en cola: ni terminados ni puestos ya.
function Cola.pendientes(settings, libros)
    local cola, salida = leer(settings), {}
    for _, libro in ipairs(libros) do
        if #salida >= Cola.tanda then break end
        if not util.arrayContains(cola, libro.path) and Datos.lectura(libro.path) ~= "terminado" then
            salida[#salida + 1] = libro
        end
    end
    return salida
end

function Cola.descartar(settings, file)
    local fuera = settings:readSetting("descartados") or {}
    fuera[file] = true
    settings:saveSetting("descartados", fuera)
    settings:flush()
end

-- Todos los libros de una carpeta y las que tiene dentro, del último añadido al primero.
function Cola.ultimos(dir)
    local todos, vistos = {}, 0
    local function recorrer(dir)
        local ok, iter, obj = pcall(lfs.dir, dir)
        if not ok then return end
        for name in iter, obj do
            if vistos >= MAX_ARCHIVOS then return end
            if name:sub(1, 1) ~= "." and not name:match("%.sdr$") then
                local path = dir .. "/" .. name
                local attr = lfs.attributes(path)
                if attr and attr.mode == "directory" then
                    recorrer(path)
                elseif attr and attr.mode == "file" then
                    vistos = vistos + 1
                    if DocumentRegistry:hasProvider(name) then
                        todos[#todos + 1] = { path, attr.modification }
                    end
                end
            end
        end
    end
    if dir then recorrer((dir:gsub("/+$", ""))) end
    table.sort(todos, function(a, b) return a[2] > b[2] end)
    return todos
end

local function buscarRecientes()
    local home = G_reader_settings:readSetting("home_dir")
    local todos = Cola.ultimos(home and ffiUtil.realpath(home))
    local salida = {}
    for _, item in ipairs(todos) do
        if #salida >= 16 then break end
        if not DocSettings:hasSidecarFile(item[1]) then salida[#salida + 1] = item[1] end
    end
    return salida
end

-- Devuelve los que caben a la vista, { file =, elegido = } y cuántos hay elegidos en total.
function Cola.montar(settings, actual)
    local huecos = Rejilla.cola(settings).columnas
    local salida, puestos = {}, {}
    if actual then puestos[actual.file] = true end
    local cola, cambia = Cola.elegidos(settings)
    if actual then
        local i = util.arrayContains(cola, actual.file)
        if i then -- ya lo estás leyendo: sale de la cola
            table.remove(cola, i)
            cambia = true
        end
    end
    if cambia then guardar(settings, cola) end
    for _, file in ipairs(cola) do
        if #salida < huecos then
            salida[#salida + 1] = { file = file, elegido = true }
        end
        puestos[file] = true
    end
    if #salida < huecos and settings:nilOrTrue("completar") then
        local descartados = settings:readSetting("descartados") or {}
        -- `empezados`: valen también los que dejaste a medias.
        local function completar(lista, maximo, empezados)
            for _, file in ipairs(lista) do
                if #salida >= huecos or maximo == 0 then return end
                if not puestos[file] and not descartados[file] and lfs.attributes(file, "mode") == "file"
                        and (not DocSettings:hasSidecarFile(file) or empezados and Datos.lectura(file) ~= "terminado") then
                    puestos[file] = true
                    salida[#salida + 1] = { file = file }
                    maximo = maximo and maximo - 1
                end
            end
        end
        if actual and actual.serie and actual.serie_num then
            -- Al terminar un libro, el que sigue en su saga es la primera sugerencia.
            local dir = actual.file:match("^(.*)/")
            local siguientes = Sagas.siguientes(actual.serie, actual.serie_num, dir)
            completar(siguientes, 2, actual.terminado)
        end
        if #salida < huecos then
            recientes = recientes or buscarRecientes()
            completar(recientes)
        end
    end
    return salida, #cola
end

return Cola
