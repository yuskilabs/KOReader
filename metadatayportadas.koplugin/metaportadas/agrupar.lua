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

-- editions_by_source: { google = { edición, … }, … }, order: ids en orden.
-- Devuelve una lista de grupos { editions = { … }, title =, author = }.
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
    local groups = {}
    for _, info in ipairs(infos) do
        local best, best_value = nil, SAME_BOOK
        for _, group in ipairs(groups) do
            local value = similarity(group.first, info, saga_heads, query_words)
            local free = not group.by_source[info.edition.source]
            -- Si esa fuente ya está en el grupo, solo cuenta un título idéntico
            -- (otra edición del mismo libro); si no lo es, será otro libro.
            if (free or value == 1) and value >= best_value and not (best and value == best_value) then
                best, best_value = group, value
            end
        end
        if not best then
            best = { first = info, by_source = {}, score = info.score }
            groups[#groups + 1] = best
        end
        local source = info.edition.source
        if not best.by_source[source] then
            best.by_source[source] = info.edition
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
