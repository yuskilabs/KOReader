--[[ Gemini hace en una sola petición lo que las fuentes no dan bien hecho:
título y autor limpios, nombre de la saga en España, sinopsis en español y
etiquetas traducidas. Es opcional: sin clave, o si falla, se usan los datos
tal cual llegan. ]]

local Config = require("metaportadas.config")
local JSON = require("json")
local Red = require("metaportadas.red")
local Texto = require("metaportadas.texto")

local Gemini = {}

-- Nombres "latest": Google los apunta siempre al modelo vigente, así el plugin
-- no deja de funcionar cuando retiran una versión.
-- Hay alguien esperando delante de la pantalla: primero el más rápido, un solo
-- intento con cada uno y poco razonamiento, que para limpiar una ficha sobra
-- (el "lite" ya viene así).
local MODELS = {
    { name = "gemini-flash-lite-latest", seconds = 12 },
    { name = "gemini-flash-latest", seconds = 20, thinking = "low" },
}
local API = "https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent"

-- Lo que se espera como mucho, sumando los dos modelos.
Gemini.LIMIT = 35
Gemini.HINT = ("Suele tardar unos segundos; como mucho, %d.\nToca para seguir sin Gemini."):format(Gemini.LIMIT)

local INSTRUCTIONS = [[
Eres bibliotecario en una biblioteca de España. Recibes en JSON las fichas de UN MISMO libro según varias fuentes y devuelves una ficha limpia.

Responde solo con un objeto JSON con estas claves:
- "titulo": título de la edición en español si alguna fuente lo trae; si no, el que haya. Sin la saga, el número, la editorial ni el año.
- "autor": nombre y apellidos del autor principal, en ese orden.
- "saga": nombre de la saga tal y como lo da la fuente, o null si ninguna indica saga.
- "numero": número del volumen dentro de la saga, o null.
- "saga_es": nombre con el que esa saga se ha publicado realmente en España. Es un dato editorial, no una traducción literal. Por ejemplo, "Red Rising" es "Amanecer rojo". Si no lo sabes, da una traducción natural al español; nunca lo dejes en otro idioma salvo que sea un nombre propio.
- "sinopsis_es": traducción natural al español de España del campo "traducir_sinopsis", sin añadir ni quitar nada y con los mismos párrafos. null si no viene ese campo.
- "etiquetas_es": las etiquetas de "traducir_etiquetas" en español, con el nombre habitual en una librería y en el mismo orden. null si no viene ese campo.

En titulo, autor, saga y numero usa solo lo que dicen las fuentes, aunque creas conocer el libro. No inventes nada.]]

local function text(value, max)
    value = Texto.line(value)
    return value and #value <= max and value or nil
end

function Gemini.isReady()
    return Config.secret("gemini") ~= nil
end

local function request(model, payload, thinking)
    return Red.json{
        url = API:format(model.name),
        private = true,
        headers = { ["x-goog-api-key"] = Config.secret("gemini") },
        block = model.seconds,
        total = model.seconds,
        tries = 1,
        json = {
            systemInstruction = { parts = { { text = INSTRUCTIONS } } },
            contents = { { role = "user", parts = { { text = JSON.encode(payload) } } } },
            generationConfig = {
                temperature = 0,
                responseMimeType = "application/json",
                thinkingConfig = thinking and { thinkingLevel = thinking } or nil,
            },
        },
    }
end

local function ask(payload)
    local err, code
    for _, model in ipairs(MODELS) do
        local data
        data, err, code = request(model, payload, model.thinking)
        if code == 400 and model.thinking then
            -- Puede que el modelo vigente no admita ese ajuste.
            data, err, code = request(model, payload)
        end
        if data then
            local candidate = type(data.candidates) == "table" and data.candidates[1]
            local content = type(candidate) == "table" and candidate.content
            local answer = {}
            for _, part in ipairs(type(content) == "table" and type(content.parts) == "table" and content.parts or {}) do
                if type(part.text) == "string" and part.thought ~= true then answer[#answer + 1] = part.text end
            end
            local body = table.concat(answer):match("%b{}")
            local ok, card = pcall(JSON.decode, body or "")
            if ok and type(card) == "table" then return card end
            err = "Gemini no devolvió una ficha válida"
        elseif code == 400 or code == 401 or code == 403 then
            break -- con otro modelo pasaría lo mismo
        end
    end
    return nil, err
end

-- editions: ediciones del mismo libro. options.synopsis / options.tags: lo que
-- hay que traducir, si hace falta.
function Gemini.polish(editions, options)
    local payload = {
        fuentes = {},
        traducir_sinopsis = options.synopsis,
        traducir_etiquetas = options.tags,
    }
    for _, edition in ipairs(editions) do
        table.insert(payload.fuentes, {
            fuente = edition.source,
            titulo = edition.title,
            autor = table.concat(edition.authors, ", "),
            saga = edition.saga,
            numero = edition.volume,
            idioma = edition.language,
        })
    end
    local card, err = ask(payload)
    if not card then return nil, err end

    local tags
    if options.tags and type(card.etiquetas_es) == "table" then
        tags = {}
        for _, tag in ipairs(card.etiquetas_es) do tags[#tags + 1] = text(tag, 60) end
    end
    return {
        title = text(card.titulo, 250),
        author = text(card.autor, 120),
        saga = text(card.saga, 120),
        volume = tonumber(card.numero),
        -- Más largo que esto no es un nombre, es una explicación.
        saga_es = text(card.saga_es, 70),
        synopsis = options.synopsis and Texto.paragraphs(card.sinopsis_es) or nil,
        tags = tags,
    }
end

-- Pregunta algo mínimo a cada modelo, para saber si va lento o qué error da.
-- Devuelve una línea por modelo.
function Gemini.test()
    local socket = require("socket")
    local out = {}
    for _, model in ipairs(MODELS) do
        local start = socket.gettime()
        local payload = { fuentes = { { fuente = "prueba", titulo = "Red Rising", autor = "Pierce Brown", saga = "Red Rising" } } }
        local data, err, code = request(model, payload, model.thinking)
        if code == 400 and model.thinking then data, err = request(model, payload) end
        local seconds = Texto.oneDecimal(socket.gettime() - start)
        local name = data and Texto.line(data.modelVersion) or model.name
        out[#out + 1] = ("%s\n%s en %s s"):format(name, data and "Responde" or "Falla: " .. tostring(err), seconds)
    end
    return table.concat(out, "\n\n")
end

-- Traduce solo una sinopsis (al elegir otra a mano).
function Gemini.translate(synopsis)
    local card, err = ask{ fuentes = {}, traducir_sinopsis = synopsis }
    if not card then return nil, err end
    local result = Texto.paragraphs(card.sinopsis_es)
    return result, not result and "sin traducción" or nil
end

return Gemini
