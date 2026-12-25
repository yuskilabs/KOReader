--[[ Junta los resultados de las distintas fuentes que son el mismo libro y
ordena los grupos por parecido con lo que se buscó.

En cada grupo hay como mucho una edición por fuente. Dos volúmenes distintos
de una saga no se mezclan nunca si se conoce su número. ]]

local Texto = require("metaportadas.texto")

local Agrupar = {}

local SAME_BOOK = 0.6

local function describe(edition)
    local title, _, volume = Texto.splitTitle(edition.title)
    local parts = Texto.parts(title)
    local words, count = Texto.words(parts.full)
    return {
        edition = edition,
        parts = parts,
        segments = Texto.segments(title),
        words = words,
        count = count,
        authors = (Texto.words(table.concat(edition.authors, " "))),
        volume = edition.volume or volume,
    }
end

-- Si una misma fuente trae "Dune" y "Dune: Mesías", o dos subtítulos distintos,
-- lo que va antes de los dos puntos es el nombre de la saga, no el del libro.
local function findSagaHeads(infos)
    local tails, sagas = {}, {}
    for _, info in ipairs(infos) do
        local key = info.edition.source .. "/" .. info.parts.head
        if tails[key] and tails[key] ~= info.parts.tail then sagas[info.parts.head] = true end
        tails[key] = tails[key] or info.parts.tail
    end
    return sagas
end

-- Unas fuentes ponen la saga delante y otras no: "La Compañía Negra 1: La primera
-- crónica", "La compañía negra. La primera crónica: Libro I" y "La primera crónica".
local function sameName(a, b)
    local sa, sb = a.segments, b.segments
    if #sa == 0 or #sb == 0 then return false end
    for i = 2, #sa do
        if #sb == 1 and sa[i] == sb[1] then return true end
        for j = 2, #sb do
            if sa[i] == sb[j] and (sa[1] == sb[1] or (a.volume and a.volume == b.volume)) then return true end
        end
    end
    if #sa == 1 then
        for j = 2, #sb do
            if sb[j] == sa[1] then return true end
        end
    end
    return false
end

-- El primer libro de una saga se vende a veces solo con el nombre de la saga:
-- "La compañía negra" es "La compañía negra. La primera crónica: Libro I".
local function isFirstOfSaga(short, long)
    return #short.segments == 1 and #long.segments > 1
        and short.segments[1] == long.segments[1]
        and short.count >= 2 and short.parts.numbers == "1"
        and long.volume == 1
end

-- 0 = libros distintos, 1 = el mismo título.
local function similarity(a, b, saga_heads, query_words)
    if next(a.authors) and next(b.authors) and Texto.shared(a.authors, b.authors) == 0 then
        return 0
    end
    if a.volume and b.volume and a.volume ~= b.volume then return 0 end
    local pa, pb = a.parts, b.parts
    if pa.full == pb.full then return 1 end
    -- "Amanecer Rojo II: Hijo dorado" y "Hijo dorado"
    if pa.tail == pb.full or pb.tail == pa.full then return 0.95 end
    if sameName(a, b) then return 0.95 end
    if isFirstOfSaga(a, b) or isFirstOfSaga(b, a) then return 0.7 end
    if pa.numbers ~= pb.numbers then return 0 end
    if pa.tail ~= "" and pb.tail ~= "" then
        if Texto.shared((Texto.words(pa.tail)), (Texto.words(pb.tail))) == 0 then return 0 end
    elseif pa.head == pb.head then
        -- Uno trae subtítulo y el otro no ("Sapiens"). Si se ha buscado justo
        -- ese subtítulo ("Dune Mesías"), el que no lo trae es otro libro.
        local tail_words = Texto.words(pa.tail .. " " .. pb.tail)
        if saga_heads[pa.head] or Texto.shared(tail_words, query_words) > 0 then return 0 end
        return 0.9
    end
    if a.count == 0 or b.count == 0 then return 0 end
    local common = Texto.shared(a.words, b.words)
    -- Con una sola palabra en común no se puede asegurar nada.
    return common >= 2 and common / math.max(a.count, b.count) or 0
end

-- Un título puede no parecerse al primero del grupo y sí, sin duda, a otro: la
-- "La compañía negra" de Apple no se parece a "La primera crónica" de Google,
-- pero Hardcover trae los dos nombres juntos.
local function similarToOther(group, info)
    for _, other in ipairs(group.members) do
        local same_author = not (next(other.authors) and next(info.authors))
            or Texto.shared(other.authors, info.authors) > 0
        if not same_author or (other.volume and info.volume and other.volume ~= info.volume) then return 0 end
    end
    for i = 2, #group.members do
        local other = group.members[i]
        if sameName(other, info) or isFirstOfSaga(info, other) or isFirstOfSaga(other, info) then return 0.65 end
    end
    return 0
end

-- Cuánto se parece una edición a la consulta: que estén todas las palabras
-- buscadas pesa más que el que sobren otras en el título.
local function relevance(info, query_words, query_count)
    if query_count == 0 then return 0 end
    local all = {}
    for word in pairs(info.words) do all[word] = true end
    for word in pairs(info.authors) do all[word] = true end
    local found = Texto.shared(query_words, all) / query_count
    local exact = info.count > 0 and Texto.shared(info.words, query_words) / info.count or 0
    return found * 0.65 + exact * 0.35
end

-- Palabras de la consulta que son del título: se quitan las de los autores
-- encontrados cuyo nombre completo está en ella.
local function titleWords(query_words, infos)
    local own = {}
    for word in pairs(query_words) do own[word] = true end
    for _, info in ipairs(infos) do
        local complete = next(info.authors) ~= nil
        for word in pairs(info.authors) do complete = complete and query_words[word] end
        if complete then
            for word in pairs(info.authors) do own[word] = nil end
        end
    end
    local count = 0
    for _ in pairs(own) do count = count + 1 end
    return own, count
end

-- editions_by_source: { google = { edición, … }, … }, order: ids en orden.
-- Devuelve una lista de grupos { editions = { … }, title =, author =, related = }.
-- related es false si el título no tiene que ver con lo buscado: las fuentes
-- rellenan con otros libros del mismo autor.
function Agrupar.group(editions_by_source, order, query)
    local query_words, query_count = Texto.words(query)
    local infos = {}
    for _, id in ipairs(order) do
        for position, edition in ipairs(editions_by_source[id] or {}) do
            local info = describe(edition)
            -- La posición que le dio la fuente desempata.
            info.score = relevance(info, query_words, query_count) - position * 0.002
            info.order = #infos
            infos[#infos + 1] = info
        end
    end
    table.sort(infos, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.order < b.order
    end)

    -- Cada edición entra en el grupo con cuyo primer libro más se parezca.
    -- Se compara solo con el primero para no encadenar volúmenes de una saga.
    local saga_heads = findSagaHeads(infos)
    local wanted, wanted_count = titleWords(query_words, infos)
    local groups = {}
    for _, info in ipairs(infos) do
        local best, best_value = nil, SAME_BOOK
        for _, group in ipairs(groups) do
            local value = similarity(group.first, info, saga_heads, query_words)
            if value < SAME_BOOK then value = similarToOther(group, info) end
            local free = not group.by_source[info.edition.source]
            -- Si esa fuente ya está en el grupo, solo cuenta un título idéntico
            -- (otra edición del mismo libro); si no lo es, será otro libro.
            if (free or value == 1) and value >= best_value and not (best and value == best_value) then
                best, best_value = group, value
            end
        end
        if not best then
            best = { first = info, members = { info }, by_source = {}, score = info.score }
            groups[#groups + 1] = best
        end
        local source = info.edition.source
        best.related = best.related or wanted_count == 0
            or Texto.shared(info.words, wanted) >= wanted_count / 2
        if not best.by_source[source] then
            best.by_source[source] = info.edition
            if info ~= best.first then table.insert(best.members, info) end
        end
    end

    local result = {}
    for _, group in ipairs(groups) do
        local editions = {}
        for _, id in ipairs(order) do editions[#editions + 1] = group.by_source[id] end
        -- Que varias fuentes coincidan es buena señal.
        group.score = group.score + 0.03 * (#editions - 1)
        result[#result + 1] = {
            editions = editions,
            title = group.first.edition.title,
            author = group.first.edition.authors[1],
            score = group.score,
            related = group.related,
            order = #result,
        }
    end
    table.sort(result, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.order < b.order
    end)
    return result
end

return Agrupar
