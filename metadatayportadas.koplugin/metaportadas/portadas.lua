--[[ Descarga de portadas a una carpeta temporal, comprobando que lo recibido
es de verdad una imagen y qué tamaño tiene. ]]

local DataStorage = require("datastorage")
local Fuentes = require("metaportadas.fuentes")
local Red = require("metaportadas.red")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")

local Portadas = {}

local FOLDER = DataStorage:getDataDir() .. "/cache/metaportadas"
local MIN_SIDE = 60 -- menos que esto es un icono, no una portada
local MAX_PIXELS = 14e6 -- más no cabe en la memoria de un Kindle al abrirla
local counter = 0

local function big(s, at, bytes)
    local n = 0
    for i = at, at + bytes - 1 do n = n * 256 + (s:byte(i) or 0) end
    return n
end

local function little(s, at, bytes)
    local n = 0
    for i = at + bytes - 1, at, -1 do n = n * 256 + (s:byte(i) or 0) end
    return n
end

local function jpegSize(s)
    local at = 3
    while at + 8 <= #s do
        if s:byte(at) ~= 0xFF then return nil end
        local marker = s:byte(at + 1)
        if marker == 0xFF then
            at = at + 1
        elseif marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
            return big(s, at + 7, 2), big(s, at + 5, 2)
        else
            at = at + 2 + big(s, at + 2, 2)
        end
    end
end

local function webpSize(s)
    local kind = s:sub(13, 16)
    if kind == "VP8X" then return little(s, 25, 3) + 1, little(s, 28, 3) + 1 end
    if kind == "VP8 " then return little(s, 27, 2) % 16384, little(s, 29, 2) % 16384 end
    if kind == "VP8L" then
        local bits = little(s, 22, 4)
        return bits % 16384 + 1, math.floor(bits / 16384) % 16384 + 1
    end
end

-- Formato y tamaño según el contenido, no según la dirección.
function Portadas.inspect(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local s = file:read(262144) or ""
    file:close()
    local kind, w, h
    if s:sub(1, 2) == "\255\216" then
        kind, w, h = "jpg", jpegSize(s)
    elseif s:sub(1, 8) == "\137PNG\r\n\26\n" then
        kind, w, h = "png", big(s, 17, 4), big(s, 21, 4)
    elseif s:sub(1, 4) == "GIF8" then
        kind, w, h = "gif", little(s, 7, 2), little(s, 9, 2)
    elseif s:sub(1, 4) == "RIFF" and s:sub(9, 12) == "WEBP" then
        kind, w, h = "webp", webpSize(s)
    end
    if w and h and w >= MIN_SIDE and h >= MIN_SIDE and w * h <= MAX_PIXELS then return kind, w, h end
end

-- Descarga una portada probando sus direcciones en orden.
local function fetch(cover, base)
    local source = Fuentes.get(cover.source)
    local reason = "sin dirección"
    for _, url in ipairs(cover.urls) do
        local ok, err = Red.file({
            url = url,
            headers = {
                ["Referer"] = source and source.referer,
                -- Sin AVIF: KOReader no sabe abrirlo.
                ["Accept"] = "image/webp,image/jpeg,image/png,image/gif;q=0.8",
            },
        }, base)
        reason = err
        if ok then
            local kind, w, h = Portadas.inspect(base)
            if kind then
                local path = base .. "." .. kind
                os.rename(base, path)
                return { path = path, w = w, h = h }
            end
            reason = "no es una imagen válida"
            os.remove(base)
        end
    end
    return nil, reason
end

-- Cuánto vale una portada. A partir de este tamaño ya llena la pantalla de un
-- Kindle, así que tener más píxeles no suma.
local ENOUGH_W, ENOUGH_H = 1100, 1650
local LOW_H = 600 -- por debajo se ve borrosa a pantalla completa

local function quality(file)
    local value = math.min(file.w, ENOUGH_W) * math.min(file.h, ENOUGH_H)
    local ratio = file.w / file.h
    -- Cuadradas (audiolibros), apaisadas o tiras: seguramente no es la del libro.
    if ratio < 0.5 or ratio > 0.9 then value = value * 0.2 end
    return value
end

-- La de más calidad de las ya descargadas. Si se parecen, gana la primera, que
-- es la de la fuente preferida. Las de la web pueden ser de otra edición o de
-- otro libro: solo ganan si las demás son pequeñas.
function Portadas.best(covers)
    local best, best_value
    for _, cover in ipairs(covers) do
        if cover.file then
            local value = quality(cover.file)
            local web = cover.source == "brave" and best and best.source ~= "brave"
            if not best or (value > best_value * 1.15 and not (web and best.file.h >= LOW_H)) then
                best, best_value = cover, value
            end
        end
    end
    return best
end

function Portadas.isGood(cover)
    return cover ~= nil and cover.file.h >= LOW_H
end

-- Trabajo para tareas.lua que descarga una portada.
function Portadas.job(cover, id)
    counter = counter + 1
    local base = ("%s/%d-%d"):format(FOLDER, os.time(), counter)
    return { id = id, run = function() return fetch(cover, base) end }
end

function Portadas.prepare()
    lfs.mkdir(DataStorage:getDataDir() .. "/cache")
    lfs.mkdir(FOLDER)
end

function Portadas.clean()
    if lfs.attributes(FOLDER, "mode") == "directory" then ffiUtil.purgeDir(FOLDER) end
end

return Portadas
