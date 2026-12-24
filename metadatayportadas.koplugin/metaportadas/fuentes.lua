-- Lista de fuentes, en orden de preferencia para mostrar y para elegir.

local Config = require("metaportadas.config")

local Fuentes = {
    require("metaportadas.fuentes.google"),
    require("metaportadas.fuentes.apple"),
    require("metaportadas.fuentes.hardcover"),
    require("metaportadas.fuentes.brave"),
}

local by_id = {}
for _, source in ipairs(Fuentes) do by_id[source.id] = source end

function Fuentes.get(id)
    return by_id[id]
end

function Fuentes.name(id)
    return by_id[id] and by_id[id].name or id
end

function Fuentes.isUsable(source)
    return Config.isSourceOn(source.id)
        and (not source.needs_key or Config.secret(source.id) ~= nil)
end

-- Fuentes que se van a consultar para buscar libros.
function Fuentes.forBooks()
    local list = {}
    for _, source in ipairs(Fuentes) do
        if source.has_books and Fuentes.isUsable(source) then list[#list + 1] = source end
    end
    return list
end

return Fuentes
