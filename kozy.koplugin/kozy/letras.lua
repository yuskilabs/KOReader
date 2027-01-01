--[[ Nombres en orden alfabético español: sin contar tildes, mayúsculas ni
comillas del principio, con la Ñ tras la N y los números por su valor. ]]

local Letras = {}

local LLANA = {}
for letra, variantes in pairs{
    a = "áàäâãåÁÀÄÂÃÅ", e = "éèëêÉÈËÊ", i = "íìïîÍÌÏÎ", o = "óòöôõÓÒÖÔÕ", u = "úùüûÚÙÜÛ", c = "çÇ", ["ñ"] = "ñÑ",
} do
    for variante in variantes:gmatch("[\xC3][\x80-\xBF]") do LLANA[variante] = letra end
end

-- En un nombre venido de un Mac, la tilde puede ir suelta detrás de su letra.
local function llano(nombre)
    return (nombre:gsub("[nN]\xCC\x83", "ñ"):gsub("\xCC[\x80-\xBF]", ""):gsub("\xC3[\x80-\xBF]", LLANA):lower()
        :gsub("^[^%w\xC3-\xDF\xE3-\xF4]+", ""))
end

local claves = setmetatable({}, { __mode = "k" }) -- una por libro de la lista

local function clave(item)
    local c = claves[item]
    if not c then
        c = llano(item.nombre):gsub("ñ", "n\xFF"):gsub("%d+", function(n) return ("0"):rep(8 - #n) .. n end)
        claves[item] = c
    end
    return c
end

-- Compara dos { nombre = }.
function Letras.antes(a, b)
    local ca, cb = clave(a), clave(b)
    if ca == cb then return a.nombre < b.nombre end
    return ca < cb
end

-- La letra por la que se busca; "#" para números y lo demás.
function Letras.inicial(nombre)
    local letra = llano(nombre):match("^[%w\xC3-\xF4][\x80-\xBF]*") or "#"
    if letra:match("^%d") then return "#" end
    return letra == "ñ" and "Ñ" or letra:upper()
end

return Letras
