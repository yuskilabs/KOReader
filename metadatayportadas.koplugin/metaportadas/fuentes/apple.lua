-- Apple Books (tienda española): géneros ya en español y portadas nítidas.

local Red = require("metaportadas.red")
local Texto = require("metaportadas.texto")

local Apple = {
    id = "apple",
    name = "Apple Books",
    referer = "https://books.apple.com/",
    has_books = true,
}

local SEARCH = "https://itunes.apple.com/search"
local SHELF_NAMES = { Libros = true, Books = true }

-- La dirección de la portada lleva el tamaño dentro: basta con cambiarlo.
local function covers(url)
    if type(url) ~= "string" then return {} end
    local list = {}
    for _, side in ipairs{ 1200, 600 } do
        local resized, changed = url:gsub("/%d+x%d+bb", ("/%dx%dbb"):format(side, side))
        if changed > 0 then list[#list + 1] = resized end
    end
    list[#list + 1] = url
    return list
end

local function toEdition(item)
    local title = type(item) == "table" and Texto.line(item.trackName)
    if not title then return nil end

    local tags = {}
    for _, genre in ipairs(type(item.genres) == "table" and item.genres or {}) do
        if type(genre) == "string" and not SHELF_NAMES[genre] then tags[#tags + 1] = genre end
    end

    local authors = {}
    for name in (Texto.line(item.artistName) or ""):gmatch("[^&]+") do
        authors[#authors + 1] = Texto.trim(name)
    end

    return {
        source = Apple.id,
        title = title,
        authors = authors,
        synopsis = Texto.paragraphs(item.description),
        year = type(item.releaseDate) == "string" and item.releaseDate:match("%d%d%d%d") or nil,
        tags = tags,
        covers = covers(item.artworkUrl100 or item.artworkUrl60),
    }
end

function Apple.search(text)
    for _, country in ipairs{ "es", "us" } do
        local data, err = Red.json{ url = Red.url(SEARCH, {
            term = text, media = "ebook", limit = 15, country = country,
        }) }
        if not data then return nil, err end
        local list = {}
        for _, item in ipairs(type(data.results) == "table" and data.results or {}) do
            list[#list + 1] = toEdition(item)
        end
        if #list > 0 then return list end
    end
    return {}
end

return Apple
