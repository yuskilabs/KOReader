--[[ Traducción de reserva con el traductor de Google, el mismo servicio que usa
KOReader y sin clave. Se pide a la vez que la revisión de Gemini: si este falla,
tarda demasiado o no está configurado, la ficha sale igualmente en español. ]]

local Red = require("metaportadas.red")
local Texto = require("metaportadas.texto")
local url_lib = require("socket.url")

local Traductor = {}

local API = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=es&dt=t"
local MAX_BYTES = 4500 -- el servicio no admite textos mucho más largos

-- Segundos que se espera como mucho.
Traductor.LIMIT = 25

local function translate(text)
    local data, err = Red.json{
        url = API,
        headers = { ["Content-Type"] = "application/x-www-form-urlencoded" },
        body = "q=" .. url_lib.escape(text),
        block = 6,
        total = 10,
        tries = 3,
        retry = 302, -- así responde cuando recibe muchas peticiones
    }
    if not data then return nil, err end
    local out = {}
    for _, piece in ipairs(type(data[1]) == "table" and data[1] or {}) do
        if type(piece) == "table" and type(piece[1]) == "string" then out[#out + 1] = piece[1] end
    end
    if #out == 0 then return nil, "sin traducción" end
    return table.concat(out)
end

-- Parte un texto largo por párrafos.
local function chunks(text)
    local list, current = {}, ""
    for line in (text .. "\n"):gmatch("(.-)\n") do
        if current ~= "" and #current + #line > MAX_BYTES then
            list[#list + 1] = current
            current = ""
        end
        current = current .. line .. "\n"
    end
    list[#list + 1] = current
    return list
end

function Traductor.synopsis(text)
    local out = {}
    for i, chunk in ipairs(chunks(text)) do
        local result, err = translate(chunk)
        if not result then return nil, err end
        out[i] = result:gsub("%s+$", "") .. "\n"
    end
    return Texto.paragraphs(table.concat(out))
end

-- Nombres cortos, uno por línea. nil si no vuelven los mismos.
local function names(list)
    local result, err = translate(table.concat(list, "\n"))
    if not result then return nil, err end
    local out = {}
    for line in (result .. "\n"):gmatch("(.-)\n") do
        line = Texto.line(line)
        if line then out[#out + 1] = line:gsub("^%l", string.upper) end
    end
    if #out ~= #list then return nil, "sin traducción" end
    return out
end

-- options: { synopsis =, tags =, saga = }, como lo devuelve Libro.pending.
-- Da una ficha con las mismas claves que la de Gemini, con lo que haya podido.
function Traductor.card(options)
    local card, err = {}, nil
    if options.synopsis then card.synopsis, err = Traductor.synopsis(options.synopsis) end
    -- La saga y las etiquetas, en una sola petición.
    local list = { options.saga }
    for _, tag in ipairs(options.tags or {}) do list[#list + 1] = tag end
    if #list > 0 then
        local found, names_err = names(list)
        err = err or names_err
        if found then
            if options.saga then card.saga_es = table.remove(found, 1) end
            if #found > 0 then card.tags = found end
        end
    end
    if next(card) == nil then return nil, err end
    card.error = err
    return card
end

return Traductor
