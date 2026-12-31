--[[ Saga y número de cada libro, para ordenar y para saber cuál sigue.

Se mira, por este orden: lo que KOzy apuntó al sacar la portada, el índice de
KOReader y el nombre del archivo («Autor [Saga 01] - Título»). ]]

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")

local Sagas = {}

local indice

local function abrir()
    indice = indice or LuaSettings:open(DataStorage:getSettingsDir() .. "/kozy_sagas.lua")
    return indice:readSetting("libros", {})
end

-- Apunta la saga de un libro. Devuelve true si no la sabía.
function Sagas.apuntar(file, serie, num)
    local libros = abrir()
    local antes = libros[file]
    if not serie then
        if not antes then return false end
        libros[file] = nil
    elseif antes and antes[1] == serie and antes[2] == num then
        return false
    else
        libros[file] = { serie, num }
    end
    indice.cambiado = true
    return true
end

function Sagas.guardar()
    if indice and indice.cambiado then
        indice.cambiado = nil
        indice:flush()
    end
end

local function consultar(sql, a, b)
    local filas = {}
    local path = DataStorage:getSettingsDir() .. "/bookinfo_cache.sqlite3"
    if lfs.attributes(path, "mode") ~= "file" then return filas end
    local ok, db = pcall(SQ3.open, path, "ro")
    if not ok then return filas end
    pcall(function()
        db:set_busy_timeout(300)
        local stmt = db:prepare(sql)
        stmt:bind(a, b)
        local row = stmt:step()
        while row do
            filas[#filas + 1] = { row[1], row[2], tonumber(row[3]) }
            row = stmt:step()
        end
        stmt:close()
    end)
    db:close()
    return filas
end

-- Devuelve una función que dice la saga y el número de un libro de esa carpeta.
function Sagas.deCarpeta(dir)
    local libros, del_indice = abrir(), {}
    for _, f in ipairs(consultar(
            "SELECT filename, series, series_index FROM bookinfo WHERE directory = ? AND series IS NOT NULL AND ? = 1;", dir .. "/", 1)) do
        del_indice[f[1]] = f
    end
    return function(path, nombre)
        local libro = libros[path]
        if libro then return libro[1], libro[2] end
        local fila = del_indice[nombre]
        if fila then return fila[2], fila[3] end
        local serie, num = nombre:match("%[(.-)%s+(%d+%.?%d*)%]")
        return serie, tonumber(num)
    end
end

-- Los libros de una saga posteriores a ese número, en orden.
function Sagas.siguientes(serie, num)
    local lista, vistos = {}, {}
    local function poner(file, n)
        if n and n > num and not vistos[file] then
            vistos[file] = true
            lista[#lista + 1] = { file, n }
        end
    end
    for file, libro in pairs(abrir()) do
        if libro[1] == serie then poner(file, libro[2]) end
    end
    for _, f in ipairs(consultar(
            "SELECT directory, filename, series_index FROM bookinfo WHERE series = ? AND series_index > ?;", serie, num)) do
        poner(f[1] .. f[2], f[3])
    end
    table.sort(lista, function(a, b) return a[2] < b[2] end)
    local files = {}
    for i, item in ipairs(lista) do files[i] = item[1] end
    return files
end

return Sagas
