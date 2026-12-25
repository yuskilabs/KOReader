--[[ La ficha final: combina lo mejor de cada fuente y permite cambiar después
cada parte (datos, sinopsis, portada) por la de otra fuente. ]]

local Config = require("metaportadas.config")
local Fuentes = require("metaportadas.fuentes")
local Texto = require("metaportadas.texto")

local Libro = {}
Libro.__index = Libro

local function firstWith(editions, test)
    for _, edition in ipairs(editions) do
        if test(edition) then return edition end
    end
end

local function sagaOf(edition)
    local title, saga, volume = Texto.splitTitle(edition.title)
    return title, edition.saga or saga, edition.volume or volume
end

-- Lo que habría que traducir de este grupo de ediciones.
function Libro.pending(editions)
    local spanish = firstWith(editions, function(e) return e.synopsis and Texto.isSpanish(e.synopsis) end)
    local any = firstWith(editions, function(e) return e.synopsis end)
    local tags
    if not firstWith(editions, function(e) return e.source == "apple" and #e.tags > 0 end) then
        local tagged = firstWith(editions, function(e) return #e.tags > 0 end)
        tags = tagged and tagged.tags
    end
    local draft = Libro.new(editions)
    return {
        synopsis = not spanish and any and any.synopsis or nil,
        tags = tags,
        saga = draft.saga and not Config.sagaAlias(draft.saga_key) and draft.saga or nil,
    }
end

-- La ficha de Gemini, con los huecos cubiertos por la traducción de reserva.
function Libro.mergeCards(card, spare)
    if not card or not spare then return card or spare end
    if not (card.synopsis and Texto.isSpanish(card.synopsis)) then card.synopsis = spare.synopsis or card.synopsis end
    card.saga_es = card.saga_es or spare.saga_es
    card.tags = card.tags or spare.tags
    return card
end

-- editions: una por fuente, ya completas. card: respuesta de Gemini o nil.
function Libro.new(editions, card, web_covers)
    local self = setmetatable({ editions = editions, card = card or {} }, Libro)

    -- Datos: mejor una edición en español, y a igualdad la primera fuente.
    local base = firstWith(editions, function(e) return e.language == "es" end) or editions[1]
    self:useData(base)
    if self.card.title then self.title = self.card.title end
    if self.card.author then self.authors = { self.card.author } end
    if not self.saga and self.card.saga then self:setSaga(self.card.saga, self.card.volume) end

    -- Sinopsis: la primera en español; si no hay, la traducida; si no, cualquiera.
    local spanish = firstWith(editions, function(e) return e.synopsis and Texto.isSpanish(e.synopsis) end)
    local any = firstWith(editions, function(e) return e.synopsis end)
    if spanish then
        self:useSynopsis(spanish)
    elseif any then
        self:useSynopsis(any, self.card.synopsis)
    end

    -- Etiquetas: las de Apple ya vienen en español.
    local apple = firstWith(editions, function(e) return e.source == "apple" and #e.tags > 0 end)
    local tagged = firstWith(editions, function(e) return #e.tags > 0 end)
    self.tags = apple and apple.tags or self.card.tags or (tagged and tagged.tags) or {}

    self:gatherCovers(web_covers or {})
    return self
end

function Libro:useData(edition)
    self.data_from = edition.source
    local title, saga, volume = sagaOf(edition)
    self.title = title
    self.authors = edition.authors
    self.publisher = edition.publisher
    self.year, self.original_year = edition.year, edition.original_year
    self.pages = edition.pages
    self.language = edition.language
    self.isbn, self.isbn10 = edition.isbn, edition.isbn10
    self.saga, self.volume, self.saga_key = nil, nil, nil
    if saga then self:setSaga(saga, volume) end

    -- Los huecos se rellenan con lo que tengan las demás.
    for _, other in ipairs(self.editions) do
        if #self.authors == 0 then self.authors = other.authors end
        self.pages = self.pages or other.pages
        self.year = self.year or other.year
        self.original_year = self.original_year or other.original_year
        self.publisher = self.publisher or other.publisher
        self.rating = self.rating or other.rating
        if not (self.isbn or self.isbn10) then self.isbn, self.isbn10 = other.isbn, other.isbn10 end
        local _, other_saga, other_volume = sagaOf(other)
        if not self.saga and other_saga then self:setSaga(other_saga, other_volume) end
    end
end

-- Nombre de saga: primero lo que el usuario corrigió otra vez, luego el nombre
-- español que da Gemini o el traductor y, si no, el original.
function Libro:setSaga(original, volume)
    self.saga_key = Texto.fold(original)
    self.saga = Config.sagaAlias(self.saga_key) or self.card.saga_es or original
    self.volume = volume or self.card.volume
end

function Libro:useSynopsis(edition, translated)
    self.synopsis_from = edition.source
    self.synopsis = translated or edition.synopsis
    self.synopsis_translated = translated ~= nil
end

function Libro:gatherCovers(web_covers)
    self.covers, self.cover = {}, nil
    for _, edition in ipairs(self.editions) do
        if #edition.covers > 0 then
            table.insert(self.covers, { source = edition.source, urls = edition.covers })
        end
    end
    for _, found in ipairs(web_covers) do
        table.insert(self.covers, { source = "brave", site = found.site, urls = { found.url, found.alt } })
    end
end

function Libro.coverLabel(cover)
    return cover.site or Fuentes.name(cover.source)
end

function Libro:sagaText()
    if not self.saga then return nil end
    local volume = Texto.volume(self.volume)
    return volume and (self.saga .. " · " .. volume) or self.saga
end

function Libro:hasSynopsisChoice()
    local n = 0
    for _, edition in ipairs(self.editions) do
        if edition.synopsis then n = n + 1 end
    end
    return n > 1
end

return Libro
