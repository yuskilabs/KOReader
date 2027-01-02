--[[ Cuántos libros se ven: columnas y filas de la biblioteca, y los de la cola.

Las portadas se hacen todo lo grandes que permita el hueco. Medidas pensadas en
la pantalla de un Voyage, sin pasar aún a píxeles. ]]

local UIManager = require("ui/uimanager")

local Rejilla = {}

local ANCHO, FORMA = 960, 219 / 322
local HUECO, NOMBRE = 28, 90 -- entre portadas, y lo que ocupa el nombre de debajo
local ALTO_BIBLIOTECA, ALTO_COLA = 1236, 322

local function entre(n, minimo, maximo, defecto)
    return math.max(minimo, math.min(maximo, tonumber(n) or defecto))
end

local function talla(columnas, alto)
    local w = math.min((ANCHO - (columnas - 1) * HUECO) / columnas, alto * FORMA)
    return w, w / FORMA
end

-- { columnas =, filas =, w =, h =, paso = lo que baja cada fila }
function Rejilla.biblioteca(settings)
    local c = entre(settings:readSetting("columnas"), 2, 6, 4)
    local f = entre(settings:readSetting("filas"), 2, 5, 3)
    local paso = ALTO_BIBLIOTECA / f
    local w, h = talla(c, paso - NOMBRE)
    return { columnas = c, filas = f, w = w, h = h, paso = math.min(paso, h + NOMBRE + 50) }
end

function Rejilla.cola(settings)
    local n = entre(settings:readSetting("en_cola"), 2, 6, 4)
    local w, h = talla(n, ALTO_COLA)
    return { columnas = n, w = w, h = h, baja = (ALTO_COLA - h) / 2 }
end

-- Dónde empieza la primera columna y cuánto hay entre una y otra, en píxeles.
function Rejilla.repartir(ancho, margen, columnas, w, maximo)
    local hueco = math.min((ancho - 2 * margen - columnas * w) / (columnas - 1), maximo)
    return (ancho - columnas * w - (columnas - 1) * hueco) / 2, hueco
end

function Rejilla.elegirBiblioteca(settings, hecho)
    local r = Rejilla.biblioteca(settings)
    UIManager:show(require("ui/widget/doublespinwidget"):new{
        title_text = "Libros por página",
        left_text = "Columnas", left_value = r.columnas, left_min = 2, left_max = 6, left_default = 4, left_precision = "%d",
        right_text = "Filas", right_value = r.filas, right_min = 2, right_max = 5, right_default = 3, right_precision = "%d",
        default_text = "Como al principio: 4 × 3",
        ok_text = "Aplicar", cancel_text = "Cerrar",
        callback = function(columnas, filas)
            settings:saveSetting("columnas", columnas)
            settings:saveSetting("filas", filas)
            settings:flush()
            hecho()
        end,
    })
end

function Rejilla.elegirCola(settings, hecho)
    UIManager:show(require("ui/widget/spinwidget"):new{
        title_text = "Libros a la vista en la cola",
        value = Rejilla.cola(settings).columnas, value_min = 2, value_max = 6, default_value = 4, precision = "%d",
        ok_text = "Aplicar", cancel_text = "Cerrar",
        callback = function(spin)
            settings:saveSetting("en_cola", spin.value)
            settings:flush()
            hecho()
        end,
    })
end

return Rejilla
