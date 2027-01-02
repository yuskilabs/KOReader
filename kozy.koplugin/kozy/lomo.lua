--[[ El lomo de las portadas: una franja a la izquierda con luz y sombra.

Se aplica al leer la portada guardada, que no cambia: así se puede quitar al
momento y no hay que preparar nada otra vez. ]]

local ffi = require("ffi")

local ANCHO = 0.092 -- del ancho de la portada

-- En cada punto: cuánto se tapa la portada y cuánto de eso es luz.
local PUNTOS = { { 0, 0.5, 0 }, { 0.3, 0.12, 0 }, { 0.52, 0.38, 0.38 }, { 0.82, 0.42, 0 }, { 1, 0, 0 } }

local franjas = {} -- por anchura: { { lo que queda de la portada, lo que se suma }, ... }

local function franja(n)
    if franjas[n] then return franjas[n] end
    local columnas, tramo = {}, 1
    for i = 1, n do
        local t = (i - 0.5) / n
        while t > PUNTOS[tramo + 1][1] do tramo = tramo + 1 end
        local a, b = PUNTOS[tramo], PUNTOS[tramo + 1]
        local f = (t - a[1]) / (b[1] - a[1])
        columnas[i] = { 1 - (a[2] + (b[2] - a[2]) * f), 255 * (a[3] + (b[3] - a[3]) * f) }
    end
    franjas[n] = columnas
    return columnas
end

-- Sobre una portada en gris (TYPE_BB8).
local function dibujar(bb)
    local w, h, paso = bb:getWidth(), bb:getHeight(), tonumber(bb.stride)
    local puntos = ffi.cast("uint8_t *", bb.data)
    for i, columna in ipairs(franja(math.max(4, math.floor(w * ANCHO + 0.5)))) do
        local queda, suma = columna[1], columna[2] + 0.5
        for p = i - 1, i - 1 + (h - 1) * paso, paso do puntos[p] = puntos[p] * queda + suma end
    end
end

local Lomo = {}

-- Se lo pone a la ficha de un libro recién leída, si tiene portada y no lo has quitado.
function Lomo.poner(ficha, settings)
    if ficha.bb and settings:nilOrTrue("lomo") then dibujar(ficha.bb) end
end

return Lomo
