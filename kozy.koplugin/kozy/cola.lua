--[[ Los libros en cola: los que eliges tú y, si quedan huecos, sugerencias. ]]

local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Sagas = require("kozy.sagas")

local Cola = { huecos = 4 }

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
    local todos = Cola.ultimos(G_reader_settings:readSetting("home_dir"))
    local salida = {}
    for _, item in ipairs(todos) do
        if #salida >= 16 then break end
        if not DocSettings:hasSidecarFile(item[1]) then salida[#salida + 1] = item[1] end
    end
    return salida
end

-- Devuelve hasta cuatro { file =, elegido = } y cuántos hay elegidos en total.
function Cola.montar(settings, actual)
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
        if #salida < Cola.huecos then
            salida[#salida + 1] = { file = file, elegido = true }
        end
        puestos[file] = true
    end
    if #salida < Cola.huecos and settings:nilOrTrue("completar") then
        local descartados = settings:readSetting("descartados") or {}
        local function completar(lista, maximo)
            for _, file in ipairs(lista) do
                if #salida >= Cola.huecos or maximo == 0 then return end
                if not puestos[file] and not descartados[file] and lfs.attributes(file, "mode") == "file"
                        and not DocSettings:hasSidecarFile(file) then
                    puestos[file] = true
                    salida[#salida + 1] = { file = file }
                    maximo = maximo and maximo - 1
                end
            end
        end
        if actual and actual.serie and actual.serie_num then
            completar(Sagas.siguientes(actual.serie, actual.serie_num), 2)
        end
        if #salida < Cola.huecos then
            recientes = recientes or buscarRecientes()
            completar(recientes)
        end
    end
    return salida, #cola
end

return Cola
