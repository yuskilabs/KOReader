--[[ Gemini hace en una sola petición lo que las fuentes no dan bien hecho:
título y autor limpios, nombre de la saga en España, sinopsis en español y
etiquetas traducidas. Es opcional: sin clave, o si falla, se usan los datos
tal cual llegan. ]]

local Config = require("metaportadas.config")
local JSON = require("json")
local Red = require("metaportadas.red")
local Texto = require("metaportadas.texto")

local Gemini = {}

-- El orden se elige en el menú. Este es el de partida: nombres "latest", que
-- Google apunta siempre al modelo vigente, con el más rápido primero.
local DEFAULT_ORDER = { "gemini-flash-lite-latest", "gemini-flash-latest" }
local API = "https://generativelanguage.googleapis.com/v1beta/models"

-- Hay alguien esperando delante de la pantalla: un solo intento por modelo.
local SECONDS = 15

-- Lo que se espera como mucho, sumando todos los modelos.
Gemini.LIMIT = 35
Gemini.HINT = ("Suele tardar unos segundos; como mucho, %d.\nToca para seguir sin Gemini."):format(Gemini.LIMIT)
Gemini.MAX_ORDER = 3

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

function Gemini.order()
    local saved = Config.get("gemini_models")
    return type(saved) == "table" and #saved > 0 and saved or DEFAULT_ORDER
end

function Gemini.setOrder(names)
    Config.set("gemini_models", #names > 0 and names or nil)
end

local function request(model, payload, thinking, seconds)
    return Red.json{
        url = API .. "/" .. model .. ":generateContent",
        private = true,
        headers = { ["x-goog-api-key"] = Config.secret("gemini") },
        block = seconds,
        total = seconds,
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

-- Para limpiar una ficha sobra con razonar poco. Los "lite" ya vienen así y los
-- 2.5 no admiten el ajuste.
local function thinkingFor(model)
    if model:find("lite", 1, true) or model:find("^gemini%-2") then return nil end
    return "low"
end

-- Pregunta a un modelo. Devuelve la ficha y la versión exacta que ha contestado,
-- o nil + motivo + código.
local function askModel(model, payload, seconds)
    local thinking = thinkingFor(model)
    local data, err, code = request(model, payload, thinking, seconds)
    if code == 400 and thinking then
        -- Puede que este modelo no admita ese ajuste.
        data, err, code = request(model, payload, nil, seconds)
    end
    if not data then return nil, err, code end
    local candidate = type(data.candidates) == "table" and data.candidates[1]
    local content = type(candidate) == "table" and candidate.content
    local answer = {}
    for _, part in ipairs(type(content) == "table" and type(content.parts) == "table" and content.parts or {}) do
        if type(part.text) == "string" and part.thought ~= true then answer[#answer + 1] = part.text end
    end
    local ok, card = pcall(JSON.decode, table.concat(answer):match("%b{}") or "")
    if ok and type(card) == "table" then return card, Texto.line(data.modelVersion) end
    return nil, "Gemini no devolvió una ficha válida"
end

local function ask(payload)
    local err
    for _, model in ipairs(Gemini.order()) do
        local card
        card, err = askModel(model, payload, SECONDS)
        if card then return card end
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

-- Prueba de modelos -------------------------------------------------------------

Gemini.TEST_LIMIT = 25

-- Los que no sirven para esto: imagen, voz, robots…
local NOT_TEXT = { "image", "banana", "tts", "live", "audio", "embedding", "transcribe", "translate",
    "omni", "robotics", "computer", "research", "customtools" }

-- Modelos de texto que admite la clave, tal y como los da Google.
function Gemini.models()
    local data, err = Red.json{
        url = API .. "?pageSize=1000",
        private = true,
        headers = { ["x-goog-api-key"] = Config.secret("gemini") },
        tries = 2,
    }
    if not data then return nil, err end
    local names = {}
    for _, model in ipairs(type(data.models) == "table" and data.models or {}) do
        local name = type(model.name) == "string" and model.name:match("^models/(gemini%-[%w%.%-]+)$")
        local usable = false
        for _, method in ipairs(type(model.supportedGenerationMethods) == "table" and model.supportedGenerationMethods or {}) do
            if method == "generateContent" then usable = true end
        end
        for _, word in ipairs(NOT_TEXT) do
            if name and name:find(word, 1, true) then usable = false end
        end
        if name and usable then names[#names + 1] = name end
    end
    if #names == 0 then return nil, "Google no ha devuelto ningún modelo" end
    return names
end

-- Una ficha de verdad: traducir y saber cómo se llama la saga en España.
local SAMPLE = {
    fuentes = { { fuente = "prueba", titulo = "Golden Son (Red Rising Saga 2)", autor = "Pierce Brown", saga = "Red Rising", numero = 2 } },
    traducir_sinopsis = "Darrow is a rebel forged by tragedy. For years he and his fellow Reds worked the mines, toiling to make the "
        .. "surface of Mars inhabitable. They were, they believed, mankind's last hope. Until Darrow discovered that it was all a lie, "
        .. "and that Red were nothing more than unwitting slaves to an elitist ruling class.",
}

-- { seconds =, saga =, spanish =, version = } o { seconds =, err = }
function Gemini.test(model)
    local socket = require("socket")
    local start = socket.gettime()
    local card, extra, code = askModel(model, SAMPLE, 20)
    local seconds = socket.gettime() - start
    if not card then
        if code == 429 then extra = "límite alcanzado o no incluido en tu clave (429)" end
        return { seconds = seconds, err = tostring(extra) }
    end
    return {
        seconds = seconds,
        saga = text(card.saga_es, 70),
        spanish = Texto.isSpanish(card.sinopsis_es),
        version = extra,
    }
end

-- Traduce solo una sinopsis (al elegir otra a mano).
function Gemini.translate(synopsis)
    local card, err = ask{ fuentes = {}, traducir_sinopsis = synopsis }
    if not card then return nil, err end
    local result = Texto.paragraphs(card.sinopsis_es)
    return result, not result and "sin traducción" or nil
end

return Gemini
