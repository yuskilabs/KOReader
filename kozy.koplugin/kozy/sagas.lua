--[[ Saga y número de cada libro, para ordenar y para saber cuál sigue.

Se mira, por este orden: lo que KOzy apuntó al sacar la portada, el índice de
KOReader y el nombre del archivo («Autor [Saga 01] - Título»). ]]

local DataStorage = require("datastorage")
local DocumentRegistry = require("document/documentregistry")
local LuaSettings = require("luasettings")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")

local Letras = require("kozy.letras")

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

-- Lo que se sabe de un libro: lo apuntado, su fila del índice { _, saga, número }
-- o lo que diga el nombre del archivo.
local function mirar(libro, fila, nombre)
    if libro then return libro[1], libro[2] end
    if fila then return fila[2], fila[3] end
    return Sagas.delNombre(nombre)
end

function Sagas.delNombre(nombre)
    local serie, num = nombre:match("%[(.-)%s+(%d+%.?%d*)%]")
    return serie, tonumber(num)
end

-- Devuelve una función que dice la saga y el número de un libro de esa carpeta.
function Sagas.deCarpeta(dir)
    local libros, del_indice = abrir(), {}
    for _, f in ipairs(consultar(
            "SELECT filename, series, series_index FROM bookinfo WHERE directory = ? AND series IS NOT NULL AND ? = 1;", dir .. "/", 1)) do
        del_indice[f[1]] = f
    end
    return function(path, nombre)
        return mirar(libros[path], del_indice[nombre], nombre)
    end
end

-- Los libros que hay sueltos en una carpeta.
function Sagas.libros(dir)
    local libros = {}
    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return libros end
    for name in iter, obj do
        local path = dir .. "/" .. name
        if name:sub(1, 1) ~= "." and DocumentRegistry:hasProvider(name) and lfs.attributes(path, "mode") == "file" then
            libros[#libros + 1] = { path = path, nombre = name }
        end
    end
    return libros
end

-- Como deCarpeta, para libros de varias carpetas: a partir de la segunda se lee
-- el índice entero de una vez, en lugar de abrirlo para cada una.
local function buscador()
    local primera, de_primera, indice_entero
    return function(path)
        local dir, nombre = path:match("^(.*)/([^/]+)$")
        if not primera then primera, de_primera = dir, Sagas.deCarpeta(dir) end
        if dir == primera then return de_primera(path, nombre) end
        if not indice_entero then
            indice_entero = {}
            for _, f in ipairs(consultar(
                    "SELECT directory || filename, series, series_index FROM bookinfo WHERE series IS NOT NULL AND ? = ?;", 1, 1)) do
                indice_entero[f[1]] = f
            end
        end
        return mirar(abrir()[path], indice_entero[path], nombre)
    end
end

-- De una lista { { path =, nombre = }, ... }, los archivos sin saga conocida.
function Sagas.desconocidos(libros)
    local saga, files = buscador(), {}
    for _, libro in ipairs(libros) do
        if not saga(libro.path) then files[#files + 1] = libro.path end
    end
    return files
end

-- Cada saga junta y por su número; los libros sueltos, detrás y por nombre.
function Sagas.ordenar(libros)
    local saga = buscador()
    for _, libro in ipairs(libros) do
        local serie, num = saga(libro.path)
        libro.serie, libro.num = serie, num or math.huge
    end
    table.sort(libros, function(a, b)
        if a.serie and b.serie then
            if a.serie ~= b.serie then return Letras.antes({ nombre = a.serie }, { nombre = b.serie }) end
            if a.num ~= b.num then return a.num < b.num end
        elseif a.serie or b.serie then
            return a.serie ~= nil
        end
        return Letras.antes(a, b)
    end)
    return libros
end

-- Junta los libros por sagas, en el orden en que aparecen: { { nombre =, libros = }, ... }
function Sagas.agrupar(libros)
    local saga, grupos = buscador(), {}
    for _, libro in ipairs(libros) do
        local serie = saga(libro.path)
        if serie then
            if not grupos[serie] then
                grupos[serie] = { nombre = serie, libros = {} }
                grupos[#grupos + 1] = grupos[serie]
            end
            table.insert(grupos[serie].libros, libro)
        end
    end
    return grupos
end

-- Los libros de una saga posteriores a ese número, en orden. Con `dir` mira
-- también los nombres de archivo de esa carpeta. Devuelve además el primer número.
function Sagas.siguientes(serie, num, dir)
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
    if dir then
        local saga = Sagas.deCarpeta(dir)
        for _, libro in ipairs(Sagas.libros(dir)) do
            local suya, n = saga(libro.path, libro.nombre)
            if suya == serie then poner(libro.path, n) end
        end
    end
    -- Los que ya no están en su sitio no cuentan.
    for i = #lista, 1, -1 do
        if lfs.attributes(lista[i][1], "mode") ~= "file" then table.remove(lista, i) end
    end
    table.sort(lista, function(a, b) return a[2] < b[2] end)
    local files = {}
    for i, item in ipairs(lista) do files[i] = item[1] end
    return files, lista[1] and lista[1][2]
end

return Sagas
