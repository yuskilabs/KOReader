--[[ Utilidades de texto: limpieza, comparación sin tildes, detección de
idioma y lectura de títulos con la saga incrustada. ]]

local util = require("util")

local Texto = {}

local FOLD = {
    ["á"] = "a", ["à"] = "a", ["ä"] = "a", ["â"] = "a", ["ã"] = "a", ["å"] = "a",
    ["é"] = "e", ["è"] = "e", ["ë"] = "e", ["ê"] = "e",
    ["í"] = "i", ["ì"] = "i", ["ï"] = "i", ["î"] = "i",
    ["ó"] = "o", ["ò"] = "o", ["ö"] = "o", ["ô"] = "o", ["õ"] = "o", ["ø"] = "o",
    ["ú"] = "u", ["ù"] = "u", ["ü"] = "u", ["û"] = "u",
    ["ñ"] = "n", ["ç"] = "c", ["ß"] = "ss", ["æ"] = "ae", ["œ"] = "oe",
    ["Á"] = "a", ["À"] = "a", ["Ä"] = "a", ["Â"] = "a", ["Å"] = "a",
    ["É"] = "e", ["È"] = "e", ["Ë"] = "e", ["Ê"] = "e",
    ["Í"] = "i", ["Ì"] = "i", ["Ï"] = "i", ["Î"] = "i",
    ["Ó"] = "o", ["Ò"] = "o", ["Ö"] = "o", ["Ô"] = "o", ["Ø"] = "o",
    ["Ú"] = "u", ["Ù"] = "u", ["Ü"] = "u", ["Û"] = "u",
    ["Ñ"] = "n", ["Ç"] = "c",
}

local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"

function Texto.trim(s)
    return (s:match("^%s*(.-)%s*$"))
end

-- Una sola línea, sin HTML. nil si no queda nada.
function Texto.line(s)
    if type(s) ~= "string" then return nil end
    s = Texto.trim(util.htmlToPlainTextIfHtml(s):gsub("%s+", " "))
    return s ~= "" and s or nil
end

-- Texto largo: quita el HTML pero respeta los párrafos.
function Texto.paragraphs(s)
    if type(s) ~= "string" then return nil end
    s = util.htmlToPlainTextIfHtml(s):gsub("\r\n?", "\n"):gsub("[ \t]+", " ")
    s = Texto.trim(s:gsub(" ?\n ?", "\n"):gsub("\n\n\n+", "\n\n"))
    return s ~= "" and s or nil
end

-- Minúsculas, sin tildes ni signos: solo para comparar, nunca para mostrar.
function Texto.fold(s)
    if type(s) ~= "string" then return "" end
    s = s:gsub("[\194-\244][\128-\191]*", function(c) return FOLD[c] or c end):lower()
    -- Los signos ASCII y los tipográficos (comillas, rayas, puntos suspensivos).
    s = s:gsub("[%p%c]", " "):gsub("\226\128[\144-\191]", " "):gsub("\194[\160-\191]", " ")
    return Texto.trim((s:gsub("%s+", " ")))
end

local EMPTY_WORDS = {}
for word in ("el la los las un una de del y en a al the an of and in to o"):gmatch("%S+") do
    EMPTY_WORDS[word] = true
end

-- Conjunto de palabras con significado, y cuántas son.
function Texto.words(s)
    local set, n = {}, 0
    for word in Texto.fold(s):gmatch("%S+") do
        if not EMPTY_WORDS[word] and not set[word] then
            set[word] = true
            n = n + 1
        end
    end
    return set, n
end

function Texto.shared(set_a, set_b)
    local n = 0
    for word in pairs(set_a) do
        if set_b[word] then n = n + 1 end
    end
    return n
end

-- Recorta sin partir una letra con tilde por la mitad.
function Texto.cut(s, max_bytes)
    if #s <= max_bytes then return s end
    local out, size = {}, 0
    for char in s:gmatch(UTF8_CHAR) do
        size = size + #char
        if size > max_bytes then break end
        out[#out + 1] = char
    end
    return Texto.trim(table.concat(out))
end

-- Las fuentes ponen 0 cuando no saben un dato.
function Texto.positive(n)
    n = tonumber(n)
    return n and n > 0 and n or nil
end

function Texto.oneDecimal(n)
    return (("%.1f"):format(n):gsub("%.", ","))
end

-- "3" en vez de "3.0", pero "2.5" tal cual.
function Texto.volume(n)
    n = tonumber(n)
    if not n then return nil end
    return n == math.floor(n) and ("%d"):format(n) or tostring(n)
end

local SPANISH = " el los las del una que con por para como pero su sus más "
local ENGLISH = " the of and is his her with from that this but their who has "

-- ¿Está escrito en español? Cuenta palabras muy frecuentes de cada idioma.
function Texto.isSpanish(s)
    if type(s) ~= "string" then return false end
    local es, en = 0, 0
    for word in s:lower():gmatch("[^%s%p]+") do
        local needle = " " .. word .. " "
        if SPANISH:find(needle, 1, true) then es = es + 1 end
        if ENGLISH:find(needle, 1, true) then en = en + 1 end
    end
    return es > en
end

-- Títulos con saga ----------------------------------------------------------

local ROMAN = { I = 1, II = 2, III = 3, IV = 4, V = 5, VI = 6, VII = 7, VIII = 8, IX = 9, X = 10 }

-- Palabras que acompañan al número pero no son el nombre de la saga.
local MARKERS = {}
for word in ("libro book vol volumen volume n no num numero number parte part tomo entrega"):gmatch("%S+") do
    MARKERS[word] = true
end

-- Quita por el final signos y marcadores: "Amanecer Rojo, Libro nº" → "Amanecer Rojo".
-- Devuelve también si había algún marcador.
local function dropMarkers(name)
    local marked = false
    while true do
        name = name:gsub("[%s,;:.#%-]+$", "")
        local rest, last = name:match("^(.-)([^%s,;:.#%-]+)$")
        if not last or not MARKERS[Texto.fold(last)] then break end
        name, marked = rest, true
    end
    return name:gsub("^[%s,;:.%-]+", ""), marked
end

-- "Amanecer Rojo, nº 2" → "Amanecer Rojo", 2. nil si no parece una saga.
local function readSaga(s)
    s = s:gsub("\226\128[\147\148]", "-"):gsub("\194[\186\176\170]", " ")
    local number, name = s:match("^%s*%a+%s+(%d+)%s+[Dd]e%s+(.+)$") -- "Libro 2 de Amanecer Rojo"
    if name and not MARKERS[Texto.fold(s:match("%a+"))] then number, name = nil, nil end
    local marked = number ~= nil
    if not number then
        local before
        before, number = s:match("^(.-[%s,;:.#%-])([%dIVX][%d.IVX]*)%s*$")
        if not number or before:match("%d%s*%-%s*$") then return nil end -- "1-3" es un lote
        marked = before:match("#%s*$") ~= nil
        local has_marker
        name, has_marker = dropMarkers(before)
        marked = marked or has_marker
    end
    local n = tonumber(number) or ROMAN[number]
    if not n or n >= 1000 or name == "" then return nil end -- un año no es un volumen
    local folded = Texto.fold(name)
    if not folded:find("%a") or folded:match("edicion$") or folded:match("edition$") then return nil end
    -- "Carlos V", "Felipe II": un solo nombre con números romanos es un rey.
    if ROMAN[number] and not marked and not name:find("%s") then return nil end
    return name, n
end

-- Separa "Hijo dorado (Amanecer Rojo 2)" en título, saga y número. Si no
-- reconoce una saga devuelve el título sin tocar.
function Texto.splitTitle(title)
    local base, inside = title:match("^(.-)%s*[%(%[]([^%(%)%[%]]+)[%)%]]%s*$")
    if base and base ~= "" then
        local saga, n = readSaga(inside)
        if saga then return base, saga, n end
    end
    return title
end

-- Título partido para comparar: { full =, head =, tail =, numbers = }, todo ya
-- plegado. Sin número se toma como el primero. "Dune: Mesías" → head "dune", tail "mesias".
function Texto.parts(title)
    local bare = title:gsub("%b()", " "):gsub("%b[]", " ")
    if Texto.fold(bare) == "" then bare = title end
    local head, tail = bare:match("^(.-)%s*[:|]%s*(.+)$")
    local numbers = {}
    for token in bare:gmatch("[^%s%p]+") do
        numbers[#numbers + 1] = tonumber(token) or ROMAN[token]
    end
    head = Texto.fold(head)
    return {
        full = Texto.fold(bare),
        head = head ~= "" and head or Texto.fold(bare),
        tail = head ~= "" and Texto.fold(tail) or "",
        numbers = #numbers > 0 and table.concat(numbers, " ") or "1",
    }
end

-- Trozos de un título largo, plegados y sin números ni "Libro I":
-- "La Compañía Negra 1: La primera crónica" → { "la compania negra", "la primera cronica" }
function Texto.segments(title)
    local bare = title:gsub("%b()", " "):gsub("%b[]", " "):gsub("%.%s", "|"):gsub("[:/]", "|")
    local list = {}
    for piece in bare:gmatch("[^|]+") do
        local kept = {}
        for token in piece:gmatch("[^%s%p]+") do
            if not (tonumber(token) or ROMAN[token] or MARKERS[Texto.fold(token)]) then kept[#kept + 1] = token end
        end
        local folded = Texto.fold(table.concat(kept, " "))
        if folded ~= "" and not folded:find("edicion") and not folded:find("edition") then list[#list + 1] = folded end
    end
    return list
end

-- "La_primera_cronica_Glen_Cook" de "Glen Cook" → "La primera cronica". Hay
-- archivos con el autor y los guiones bajos metidos en el propio título.
function Texto.withoutAuthor(title, author)
    title = Texto.line((title:gsub("_", " "))) or title
    local names, count = {}, 0
    for word in Texto.fold(author):gmatch("%S+") do names[word] = true; count = count + 1 end
    local tokens = {}
    for token in title:gmatch("%S+") do tokens[#tokens + 1] = token end
    if count < 2 or #tokens <= count then return title end
    local function isAuthor(first)
        local seen, n = {}, 0
        for i = first, first + count - 1 do
            local word = Texto.fold(tokens[i])
            if not names[word] or seen[word] then return false end
            seen[word] = true
            n = n + 1
        end
        return n == count
    end
    local rest
    if isAuthor(#tokens - count + 1) then
        rest = table.concat(tokens, " ", 1, #tokens - count)
    elseif isAuthor(1) then
        rest = table.concat(tokens, " ", count + 1)
    end
    rest = rest and rest:gsub("^[%s%-,:]+", ""):gsub("[%s%-,:]+$", "")
    return rest and Texto.fold(rest) ~= "" and rest or title
end

-- Consulta a partir del nombre de archivo: entiende el propio patrón de
-- renombrado ("Autor [Saga 02] - Título") y los guiones bajos.
function Texto.queryFromFilename(name)
    name = name:gsub("%.[%w]+$", ""):gsub("_", " ")
    name = name:gsub("%b[]", " "):gsub("%b()", " ")
    local before, after = name:match("^(.-)%s+%-%s+(.+)$")
    if before then name = Texto.withoutAuthor(before, after) .. " " .. after end
    name = name:gsub("%s+%-%s+", " ")
    return Texto.trim((name:gsub("%s+", " ")))
end

return Texto
