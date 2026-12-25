-- Hardcover: la mejor para sagas, número de volumen y valoración. Las
-- sinopsis suelen venir en inglés. Necesita un token gratuito.

local Config = require("metaportadas.config")
local Red = require("metaportadas.red")
local Texto = require("metaportadas.texto")

local Hardcover = {
    id = "hardcover",
    name = "Hardcover",
    referer = "https://hardcover.app/",
    has_books = true,
    needs_key = true,
}

local API = "https://api.hardcover.app/v1/graphql"

local FIND = [[query Buscar($texto: String!) {
  search(query: $texto, query_type: "Book", per_page: 8, page: 1) { ids }
}]]

local LOAD = [[query Cargar($ids: [Int!]) {
  books(where: {id: {_in: $ids}}) {
    id title description release_year pages rating
    cached_image cached_contributors
    book_series { position series { name } }
  }
  editions(
    where: {book_id: {_in: $ids}, language: {code2: {_eq: "es"}}}
    order_by: {users_count: desc_nulls_last}
  ) {
    book_id title isbn_13 isbn_10 release_year pages reading_format_id
    publisher { name }
    cached_image
  }
}]]

local AUDIOBOOK = 2

local function ask(query, variables)
    local data, err = Red.json{
        url = API,
        private = true,
        headers = { authorization = "Bearer " .. (Config.secret("hardcover") or "") },
        json = { query = query, variables = variables },
    }
    if not data then return nil, err end
    if type(data.errors) == "table" and data.errors[1] then
        return nil, tostring(data.errors[1].message)
    end
    return type(data.data) == "table" and data.data or nil, "respuesta vacía"
end

local function field(value, name)
    return type(value) == "table" and value[name] or nil
end

local function authors(contributors)
    local list = {}
    for _, entry in ipairs(type(contributors) == "table" and contributors or {}) do
        -- Sin "contribution" es el autor; con ella, traductor, ilustrador…
        local role = field(entry, "contribution")
        local name = Texto.line(field(field(entry, "author"), "name"))
        if name and (type(role) ~= "string" or role == "" or role == "Author") then
            list[#list + 1] = name
        end
    end
    return list
end

local function year(value)
    value = tonumber(value)
    return value and ("%d"):format(value) or nil
end

local function toEdition(book, spanish)
    local title = Texto.line(field(spanish, "title")) or Texto.line(book.title)
    if not title then return nil end
    -- Con varias series ("Cosmere" y "Nacidos de la bruma") vale la que numera el libro.
    local saga
    for _, entry in ipairs(type(book.book_series) == "table" and book.book_series or {}) do
        if not saga or (not tonumber(saga.position) and tonumber(entry.position)) then saga = entry end
    end
    local covers = {}
    for _, origin in ipairs{ spanish or false, book } do
        local url = origin and field(origin.cached_image, "url")
        if type(url) == "string" and url ~= "" then covers[#covers + 1] = url end
    end
    return {
        source = Hardcover.id,
        title = title,
        authors = authors(book.cached_contributors),
        saga = Texto.line(field(field(saga, "series"), "name")),
        volume = tonumber(field(saga, "position")),
        synopsis = Texto.paragraphs(book.description),
        publisher = Texto.line(field(field(spanish, "publisher"), "name")),
        -- El año de la obra original no es el de la edición española.
        year = year(field(spanish or book, "release_year")),
        pages = Texto.positive(field(spanish, "pages")) or Texto.positive(book.pages),
        language = spanish and "es" or nil,
        rating = Texto.positive(book.rating),
        isbn = Texto.line(field(spanish, "isbn_13")),
        isbn10 = Texto.line(field(spanish, "isbn_10")),
        tags = {},
        covers = covers,
    }
end

function Hardcover.search(text)
    local found, err = ask(FIND, { texto = text })
    if not found then return nil, err end
    local ids, rank = {}, {}
    for _, id in ipairs(type(field(found.search, "ids")) == "table" and found.search.ids or {}) do
        id = tonumber(id)
        if id then
            ids[#ids + 1] = id
            rank[id] = #ids
        end
    end
    if #ids == 0 then return {} end

    local data
    data, err = ask(LOAD, { ids = ids })
    if not data then return nil, err end

    local spanish = {}
    for _, edition in ipairs(type(data.editions) == "table" and data.editions or {}) do
        if tonumber(edition.reading_format_id) ~= AUDIOBOOK and not spanish[edition.book_id] then
            spanish[edition.book_id] = edition
        end
    end
    local books = type(data.books) == "table" and data.books or {}
    table.sort(books, function(a, b) return (rank[a.id] or 99) < (rank[b.id] or 99) end)

    local list = {}
    for _, book in ipairs(books) do list[#list + 1] = toEdition(book, spanish[book.id]) end
    return list
end

return Hardcover
