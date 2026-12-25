-- Google Books: buenas sinopsis en español e ISBN. La clave es opcional, pero
-- sin ella Google rechaza casi todas las consultas (429).

local Config = require("metaportadas.config")
local Red = require("metaportadas.red")
local Texto = require("metaportadas.texto")
local url_lib = require("socket.url")

local Google = {
    id = "google",
    name = "Google Books",
    referer = "https://books.google.com/",
    has_books = true,
}

local VOLUMES = "https://www.googleapis.com/books/v1/volumes"

local COVER_SIZES = { "extraLarge", "large", "medium", "small", "thumbnail", "smallThumbnail" }

local function covers(links)
    local list = {}
    if type(links) ~= "table" then return list end
    for _, size in ipairs(COVER_SIZES) do
        local url = links[size]
        if type(url) == "string" and url ~= "" then
            list[#list + 1] = url:gsub("^http:", "https:"):gsub("&edge=curl", "")
        end
    end
    return list
end

local function lines(list)
    local out = {}
    for _, item in ipairs(type(list) == "table" and list or {}) do
        local text = Texto.line(item)
        if text then out[#out + 1] = text end
    end
    return out
end

local function isbns(list)
    local found = {}
    for _, entry in ipairs(type(list) == "table" and list or {}) do
        local code = Texto.line(entry.identifier)
        if entry.type == "ISBN_13" then found.isbn = code end
        if entry.type == "ISBN_10" then found.isbn10 = code end
    end
    return found.isbn, found.isbn10
end

-- Hay sagas en las que el título del libro va en el subtítulo ("El Señor de los
-- Anillos" / "Las dos torres"). Lo que solo es publicidad se descarta.
local FILLER = { "^una novela", "^novela", "^a novel", "edicion", "edition", "^bestseller", "^premio" }

local function fullTitle(info)
    local title, subtitle = Texto.line(info.title), Texto.line(info.subtitle)
    if not title or not subtitle or #subtitle > 80 then return title end
    local folded = Texto.fold(subtitle)
    for _, pattern in ipairs(FILLER) do
        if folded:find(pattern) then return title end
    end
    return title .. ": " .. subtitle
end

local function toEdition(volume)
    local info = type(volume) == "table" and volume.volumeInfo
    local title = type(info) == "table" and fullTitle(info)
    if not title then return nil end

    -- "Fiction / Fantasy / Epic" son en realidad tres etiquetas.
    local tags, seen = {}, {}
    for _, category in ipairs(lines(info.categories)) do
        for tag in category:gmatch("[^/]+") do
            tag = Texto.trim(tag)
            if tag ~= "" and tag ~= "General" and not seen[tag] then
                seen[tag] = true
                tags[#tags + 1] = tag
            end
        end
    end

    local isbn, isbn10 = isbns(info.industryIdentifiers)
    return {
        source = Google.id,
        ref = volume.id,
        title = title,
        authors = lines(info.authors),
        synopsis = Texto.paragraphs(info.description),
        publisher = Texto.line(info.publisher),
        year = type(info.publishedDate) == "string" and info.publishedDate:match("%d%d%d%d") or nil,
        pages = Texto.positive(info.pageCount),
        language = Texto.line(info.language),
        tags = tags,
        isbn = isbn,
        isbn10 = isbn10,
        covers = covers(info.imageLinks),
    }
end

local function request(url, query)
    query.key = Config.secret("google")
    query.country = "ES"
    return Red.json{ url = Red.url(url, query), private = true }
end

function Google.search(text)
    local err
    for _, language in ipairs{ "es", false } do
        local data
        data, err = request(VOLUMES, {
            q = text,
            printType = "books",
            maxResults = 12,
            langRestrict = language or nil,
        })
        if not data then return nil, err end
        local list = {}
        for _, volume in ipairs(type(data.items) == "table" and data.items or {}) do
            list[#list + 1] = toEdition(volume)
        end
        if #list > 0 then return list end
    end
    return {}
end

-- La ficha completa trae portadas grandes y la sinopsis entera.
function Google.complete(edition)
    local data = edition.ref and request(VOLUMES .. "/" .. url_lib.escape(edition.ref), { projection = "full" })
    local full = data and toEdition(data)
    if not full then return edition end
    for field, value in pairs(full) do
        local empty = type(value) == "table" and #value == 0
        if not empty then edition[field] = value end
    end
    return edition
end

return Google
