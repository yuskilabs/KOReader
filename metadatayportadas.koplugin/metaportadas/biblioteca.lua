--[[ Todo lo que toca los libros del usuario: leer lo que ya se sabe de ellos,
guardar metadatos y portada propios de KOReader y renombrar el archivo. El
contenido del libro no se modifica nunca, salvo para quitar una saga equivocada
de un EPUB cuando el usuario lo pide. ]]

local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local Epub = require("metaportadas.epub")
local Event = require("ui/event")
local Texto = require("metaportadas.texto")
local UIManager = require("ui/uimanager")
local Utf8Proc = require("ffi/utf8proc")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")

local Biblioteca = {}

local BOOK_TYPES = {}
for ext in ("epub pdf mobi azw azw3 kfx prc fb2 cbz cbr djvu docx rtf txt html chm"):gmatch("%S+") do
    BOOK_TYPES[ext] = true
end

function Biblioteca.isBook(path)
    local name = ffiUtil.basename(path)
    local ext = name:match("%.([^.]+)$")
    if not ext or name:sub(1, 1) == "." then return false end
    -- "novela.fb2.zip" también cuenta.
    return BOOK_TYPES[ext:lower()] or name:lower():match("%.fb2%.zip$") ~= nil
end

function Biblioteca.booksIn(folder)
    local list = {}
    local ok, iter, dir = pcall(lfs.dir, folder)
    if not ok then return list end
    for name in iter, dir do
        local path = ffiUtil.joinPath(folder, name)
        if Biblioteca.isBook(name) and lfs.attributes(path, "mode") == "file" then
            list[#list + 1] = path
        end
    end
    table.sort(list)
    return list
end

-- La interfaz viva en este momento. Tras un reposo largo KOReader puede haber
-- creado otra, así que se pregunta cada vez en lugar de guardarla.
function Biblioteca.ui()
    local FileManager = package.loaded["apps/filemanager/filemanager"]
    local ReaderUI = package.loaded["apps/reader/readerui"]
    return FileManager and FileManager.instance or ReaderUI and ReaderUI.instance
end

local function isOpen(path)
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local reader = ReaderUI and ReaderUI.instance
    return reader and reader.document and reader.document.file == path
end

-- Metadatos del propio libro, sin los cambios hechos a mano.
local function originalProps(path)
    local custom = DocSettings:findCustomMetadataFile(path)
    if custom then
        local props = DocSettings.openSettingsFile(custom):readSetting("doc_props")
        if type(props) == "table" then return props end
    end
    local ui = Biblioteca.ui()
    if not (ui and ui.bookinfo) then return {} end
    local ok, props = pcall(ui.bookinfo.getDocProps, ui.bookinfo, path)
    if not ok or type(props) ~= "table" then return {} end
    local copy = {}
    for key, value in pairs(props) do
        if key ~= "display_title" and type(value) ~= "table" then copy[key] = value end
    end
    return copy
end

-- ¿Se le han aplicado ya metadatos propios?
function Biblioteca.isReviewed(path)
    return DocSettings:findCustomMetadataFile(path) ~= nil
end

-- Texto con el que empezar a buscar.
function Biblioteca.suggestQuery(path)
    local props = originalProps(path)
    local title = Texto.line(props.title)
    if not title then return Texto.queryFromFilename(ffiUtil.basename(path)) end
    title = Texto.splitTitle(title)
    local author = type(props.authors) == "string" and Texto.line(props.authors:match("[^\n;]+"))
    -- "Lynch, Scott" → "Scott Lynch"
    if author then author = author:gsub("^([^,]+),%s*([^,]+)$", "%2 %1") end
    return author and (Texto.withoutAuthor(title, author) .. " " .. author) or Texto.line((title:gsub("_", " ")))
end

-- La saga que trae el propio archivo. KOReader no permite ocultarla.
function Biblioteca.ownSaga(path)
    return Texto.line(originalProps(path).series)
end

-- Quitar la saga de dentro del archivo -----------------------------------------

local ORIGINALS = DataStorage:getDataDir() .. "/metaportadas_originales"

-- Por qué no se puede quitar, o nil si se puede.
function Biblioteca.sagaObstacle(path)
    if not path:lower():match("%.epub$") then return "solo sé quitarla de los epub" end
    if isOpen(path) then return "el libro está abierto; ciérralo y vuelve a aplicar" end
end

-- KOReader puede guardar el progreso según el contenido del archivo ("hash").
-- Entonces la copia tiene que tener la misma huella, o el progreso se perdería.
local function usesHash(path)
    if G_reader_settings:readSetting("document_metadata_folder") == "hash" then return true end
    local _, location = DocSettings:findSidecarFile(path)
    return location == "hash"
end

-- Trabajo para tareas.lua: prepara al lado del libro la copia sin la saga.
function Biblioteca.sagaJob(path)
    local by_hash = usesHash(path)
    return { id = "epub", run = function()
        local copy = path .. ".nuevo"
        Epub.removeSaga(path, copy)
        local util = require("util")
        if by_hash and util.partialMD5(copy) ~= util.partialMD5(path) then
            return nil, "KOReader perdería tu progreso en este libro"
        end
        return true
    end }
end

function Biblioteca.discardSagaJob(path)
    os.remove(path .. ".nuevo")
end

local function forgetSaga(settings)
    local props = settings:readSetting("doc_props")
    if type(props) ~= "table" then return false end
    props.series, props.series_index = nil, nil
    settings:saveSetting("doc_props", props)
    return true
end

-- Pone la copia en el sitio del libro y guarda el original aparte. Devuelve la
-- ruta del original, o nil + motivo.
function Biblioteca.finishSagaJob(path)
    lfs.mkdir(ORIGINALS)
    local name = ffiUtil.basename(path)
    local kept, n = ORIGINALS .. "/" .. name, 1
    while lfs.attributes(kept, "mode") do
        n = n + 1
        kept = ("%s/%d - %s"):format(ORIGINALS, n, name)
    end
    local dates = lfs.attributes(path)
    local ok, err = os.rename(path, kept)
    if ok then
        ok, err = os.rename(path .. ".nuevo", path)
        if not ok then os.rename(kept, path) end
    end
    if not ok then
        Biblioteca.discardSagaJob(path)
        return nil, err
    end
    -- Con la misma fecha, para que no cambie de sitio al ordenar la biblioteca.
    lfs.touch(path, dates.access, dates.modification)

    -- KOReader guarda copias de los datos del archivo: también ahí sobra.
    pcall(function()
        if DocSettings:hasSidecarFile(path) then
            local settings = DocSettings:open(path)
            if forgetSaga(settings) then settings:flush() end
        end
        local custom = DocSettings:findCustomMetadataFile(path)
        if custom then
            local settings = DocSettings.openSettingsFile(custom)
            if forgetSaga(settings) then settings:flushCustomMetadata(path) end
        end
    end)
    return kept
end

-- values: solo los campos que hay que cambiar.
function Biblioteca.saveProps(path, values)
    local existing = DocSettings:findCustomMetadataFile(path)
    local settings
    if existing then
        settings = DocSettings.openSettingsFile(existing)
    else
        settings = DocSettings.openSettingsFile()
        settings:saveSetting("doc_props", originalProps(path))
    end
    local props = settings:readSetting("custom_props")
    props = type(props) == "table" and props or {}
    for key, value in pairs(values) do
        props[key] = value or nil -- false = borrar
    end
    settings:saveSetting("custom_props", props)
    return settings:flushCustomMetadata(path) == true
end

function Biblioteca.saveCover(path, image)
    -- La anterior se aparta en vez de sobrescribirla: puede tener otro formato
    -- (quedarían dos) y, si algo falla, hay que poder recuperarla.
    local previous = DocSettings:findCustomCoverFile(path)
    local aside = previous and previous .. ".anterior"
    if previous then os.rename(previous, aside) end
    local ok = DocSettings:flushCustomCover(path, image) == true
    -- KOReader no comprueba si la copia cabía en el disco.
    local saved = ok and DocSettings:findCustomCoverFile(path)
    ok = saved and lfs.attributes(saved, "size") == lfs.attributes(image, "size") or false
    if previous then
        if ok then os.remove(aside) else os.rename(aside, previous) end
    end
    return ok
end

-- Avisa a KOReader para que refresque listas y miniaturas.
function Biblioteca.announce(path)
    UIManager:broadcastEvent(Event:new("InvalidateMetadataCache", path))
    UIManager:broadcastEvent(Event:new("BookMetadataChanged"))
end

-- Renombrado ----------------------------------------------------------------

local MAX_NAME = 180 -- bytes; el límite habitual es 255

local function safe(s)
    s = (s or ""):gsub('[/\\:*?"<>|%c]', " ")
    return Texto.trim((s:gsub("%s+", " ")))
end

-- "Autor [Saga 02] - Título" o "Autor - Título".
function Biblioteca.fileName(book)
    local title, author = safe(book.title), safe(book.authors[1])
    if title == "" then return nil end
    local name = title
    if author ~= "" then
        local saga = safe(book.saga)
        if saga ~= "" then
            local volume = Texto.volume(book.volume)
            if volume then
                if volume:match("^%d$") then volume = "0" .. volume end
                saga = saga .. " " .. volume
            end
            author = author .. " [" .. saga .. "]"
        end
        name = author .. " - " .. title
    end
    -- Al final, FAT32 pierde puntos y espacios; al principio, un punto oculta el archivo.
    name = Texto.cut(name, MAX_NAME):gsub("[%s.]+$", ""):gsub("^[%s.]+", "")
    return name ~= "" and name or nil
end

-- Ruta nueva, o nil + motivo si no hay nada que renombrar.
function Biblioteca.planRename(path, book)
    local name = Biblioteca.fileName(book)
    if not name then return nil, "falta el título" end
    local ext = path:lower():match("%.fb2%.zip$") and path:sub(-8) or path:match("%.[^./]+$") or ""
    local target = ffiUtil.joinPath(ffiUtil.dirname(path), name .. ext)
    if target == path then return nil, "ya se llama así" end
    if isOpen(path) then return nil, "el libro está abierto" end
    -- En la memoria del Kindle (FAT32) "libro.sdr" y "Libro.sdr" son la misma
    -- carpeta: al mover los ajustes, KOReader los copiaría sobre sí mismos y
    -- luego los borraría, con el progreso y las notas. Por eso no se permite.
    if Utf8Proc.lowercase(target) == Utf8Proc.lowercase(path) then
        return nil, "solo cambiarían las mayúsculas"
    end
    if lfs.attributes(target, "mode") then
        return nil, "ya hay otro archivo con ese nombre"
    end
    return target
end

function Biblioteca.rename(path, target)
    local ok, err = os.rename(path, target)
    if not ok then return false, err end
    DocSettings.updateLocation(path, target)
    require("readhistory"):updateItem(path, target)
    require("readcollection"):updateItem(path, target)
    return true
end

return Biblioteca
