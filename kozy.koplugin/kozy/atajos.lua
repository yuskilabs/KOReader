--[[ Los atajos de la barra. Cada uno es una acción normal de KOReader, la misma
lista que usan los gestos, así que vale cualquiera, también las de otros plugins.
Se guardan como { accion = { nombre = valor }, nombre =, icono = }. ]]

local Dispatcher = require("dispatcher")
local UIManager = require("ui/uimanager")
local util = require("util")

local Panel = require("kozy.panel")

-- Hay dos juegos: la barra del inicio y los accesos del menú al leer.
local Atajos = { total = 5, total_lectura = 6 }

-- acción, nombre corto, dibujo. Las cinco primeras son la barra de fábrica.
local FRECUENTES = {
    { "toggle_wifi", "Wi-Fi", "wifi" },
    { "toggle_frontlight", "Brillo", "luz" },
    { "kozy_buscar", "Buscar", "buscar" },
    { "kozy_salir", "Salir", "salir" },
    { "kozy_mas", "Menú", "menu" },
    { "show_frontlight_dialog", "Ajustar luz", "regular" },
    { "history", "Historial", "historial" },
    { "favorites", "Favoritos", "favoritos" },
    { "collections", "Colecciones", "colecciones" },
    { "night_mode", "Modo noche", "noche" },
    { "stats_calendar_view", "Calendario", "calendario" },
    { "zlibrary_search", "Z-library", "nube" },
    { "suspend", "Suspender", "apagar" },
    { "restart", "Reiniciar", "reiniciar" },
    { "show_menu", "Menú KOReader", "ajustes" },
    { "kozy_red", "Elegir red", "red" },
}

-- Lo mismo al leer. Los seis primeros son los de fábrica.
local FRECUENTES_LECTURA = {
    { "toggle_wifi", "Wi-Fi", "wifi" },
    { "toggle_frontlight", "Brillo", "luz" },
    { "night_mode", "Noche", "noche" },
    { "toc", "Índice", "indice" },
    { "fulltext_search", "Buscar", "buscar" },
    { "kozy", "Inicio", "casa" },
    { "show_frontlight_dialog", "Ajustar luz", "regular" },
    { "show_config_menu", "Letra", "letra" },
    { "toggle_bookmark", "Marcar", "marcador" },
    { "bookmarks", "Marcadores", "colecciones" },
    { "skim", "Ir a página", "siguiente" },
    { "book_info", "Ficha", "libro" },
    { "stats_calendar_view", "Calendario", "calendario" },
    { "history", "Historial", "historial" },
    { "suspend", "Suspender", "apagar" },
    { "kozy_red", "Elegir red", "red" },
}

local function esLectura(plugin) return plugin.ui.document ~= nil end
local function frecuentes(plugin) return esLectura(plugin) and FRECUENTES_LECTURA or FRECUENTES end

local ICONOS = { "wifi", "red", "luz", "regular", "noche", "buscar", "lupa_libro", "nube", "descargar", "salir", "reiniciar",
    "apagar", "menu", "ajustes", "historial", "calendario", "grafica", "favoritos", "corazon", "marcador", "colecciones",
    "biblioteca", "carpeta", "libro", "casa", "indice", "letra", "atajo" }

local function accionDe(atajo)
    for accion in pairs(atajo and atajo.accion or {}) do
        if accion ~= "settings" then return accion end
    end
end

function Atajos.leer(plugin)
    local lista = plugin.settings:readSetting(esLectura(plugin) and "atajos_lectura" or "atajos")
    if not lista then
        lista = {}
        for i = 1, Atajos.cuantos(plugin) do lista[i] = { accion = { [frecuentes(plugin)[i][1]] = true } } end
    end
    return lista
end

function Atajos.cuantos(plugin)
    return esLectura(plugin) and Atajos.total_lectura or Atajos.total
end

local function cambiar(plugin, hacer)
    local lista = util.tableDeepCopy(Atajos.leer(plugin))
    hacer(lista)
    plugin.settings:saveSetting(esLectura(plugin) and "atajos_lectura" or "atajos", lista)
    plugin.settings:flush()
    if plugin.rapido then plugin.rapido:recargar() end
    if plugin.pantalla then plugin.pantalla:recargar() end
end

-- Los dibujos que cambian con el estado del Kindle.
local ESTADO = {
    toggle_wifi = function()
        local NetworkMgr = require("ui/network/manager")
        if not NetworkMgr:isWifiOn() then return "wifi_no" end
        return NetworkMgr:isConnected() and "wifi" or "wifi_buscando"
    end,
    toggle_frontlight = function()
        local Device = require("device")
        if not Device:hasFrontlight() then return "luz" end
        return Device:getPowerDevice():isFrontlightOn() and "luz" or "luz_no"
    end,
    night_mode = function()
        return G_reader_settings:isTrue("night_mode") and "noche_si" or "noche"
    end,
}

local function dibujoActual(accion, dibujo)
    if not ESTADO[accion] then return dibujo end
    local ok, actual = pcall(ESTADO[accion])
    return ok and actual or dibujo
end

-- Nombre y dibujo de un atajo, o nil si está vacío.
function Atajos.aspecto(atajo, plugin)
    local accion = accionDe(atajo)
    if not accion then return nil end
    local nombre, icono
    for _, lista in ipairs{ plugin and frecuentes(plugin) or FRECUENTES, FRECUENTES_LECTURA } do
        for _, f in ipairs(lista) do
            if not nombre and f[1] == accion then nombre, icono = f[2], dibujoActual(accion, f[3]) end
        end
    end
    if not nombre then
        Dispatcher:init()
        nombre, icono = Dispatcher:getNameFromItem(accion, atajo.accion, true), "atajo"
    end
    return atajo.nombre or nombre, atajo.icono or icono
end

-- Los que solo encienden o apagan algo: el menú de lectura sigue abierto.
function Atajos.conmuta(atajo)
    return ESTADO[accionDe(atajo)] ~= nil
end

function Atajos.ejecutar(atajo)
    if accionDe(atajo) then Dispatcher:execute(atajo.accion) end
end

-- Al mantener pulsado un atajo: todo lo que se puede cambiar de él.
function Atajos.editar(plugin, i)
    local atajo = Atajos.leer(plugin)[i]
    local nombre = Atajos.aspecto(atajo, plugin)
    if not nombre then return Atajos.elegirAccion(plugin, i) end
    local items = {}
    local function mover(d)
        return function()
            cambiar(plugin, function(lista) lista[i], lista[i + d] = lista[i + d], lista[i] end)
            Atajos.editar(plugin, i + d)
        end
    end
    if accionDe(atajo) == "toggle_wifi" then
        items[1] = { icono = "red", texto = "Elegir red", tocar = function() require("kozy.redes").elegir() end }
    end
    if i > 1 then items[#items + 1] = { icono = "anterior", texto = "Mover a la izquierda", tocar = mover(-1) } end
    if i < Atajos.cuantos(plugin) then items[#items + 1] = { icono = "siguiente", texto = "Mover a la derecha", tocar = mover(1) } end
    items[#items + 1] = { icono = "atajo", texto = "Cambiar acción", tocar = function() Atajos.elegirAccion(plugin, i) end }
    items[#items + 1] = { icono = "dibujo", texto = "Cambiar icono", tocar = function() Atajos.elegirIcono(plugin, i) end }
    items[#items + 1] = { icono = "lapiz", texto = "Cambiar nombre", tocar = function() Atajos.escribirNombre(plugin, i) end }
    items[#items + 1] = { icono = "quitar", texto = "Quitar", tocar = function()
        cambiar(plugin, function(lista) lista[i] = {} end)
    end }
    Panel.abrir{ titulo = "Atajo «" .. nombre .. "»", columnas = 3, items = items }
end

function Atajos.elegirAccion(plugin, i)
    local actual = accionDe(Atajos.leer(plugin)[i])
    local items = {}
    for _, f in ipairs(frecuentes(plugin)) do
        items[#items + 1] = { icono = f[3], texto = f[2], actual = f[1] == actual, tocar = function()
            cambiar(plugin, function(lista) lista[i] = { accion = { [f[1]] = true } } end)
        end }
    end
    items[#items + 1] = { icono = "mas", texto = "Otra acción…", tocar = function()
        UIManager:show(require("ui/widget/infomessage"):new{
            text = "Cualquier acción de KOReader o de otro plugin se elige en Herramientas › KOzy › Atajo " .. i .. ".",
        })
    end }
    Panel.abrir{ titulo = "¿Qué hace este botón?", items = items }
end

function Atajos.elegirIcono(plugin, i)
    local atajo = Atajos.leer(plugin)[i]
    local _, actual = Atajos.aspecto(atajo)
    local items = {}
    if ESTADO[accionDe(atajo)] then
        items[1] = { icono = "auto", actual = not atajo.icono, tocar = function()
            cambiar(plugin, function(lista) lista[i].icono = nil end)
        end }
        if not atajo.icono then actual = nil end
    end
    for _, icono in ipairs(ICONOS) do
        items[#items + 1] = { icono = icono, actual = icono == actual, tocar = function()
            cambiar(plugin, function(lista) lista[i].icono = icono end)
        end }
    end
    Panel.abrir{ titulo = items[1].icono == "auto" and "Elige un icono (el primero cambia solo)" or "Elige un icono", columnas = 5, items = items }
end

function Atajos.escribirNombre(plugin, i)
    local dialog
    dialog = require("ui/widget/inputdialog"):new{
        title = "Nombre del atajo",
        input = Atajos.aspecto(Atajos.leer(plugin)[i], plugin),
        buttons = { {
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Guardar", is_enter_default = true, callback = function()
                local nombre = util.trim(dialog:getInputText())
                UIManager:close(dialog)
                cambiar(plugin, function(lista) lista[i].nombre = nombre ~= "" and nombre or nil end)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Atajos.editarBarra(plugin)
    local items = {}
    for i, atajo in ipairs(Atajos.leer(plugin)) do
        local nombre, icono = Atajos.aspecto(atajo)
        items[i] = { icono = icono or "anadir", texto = nombre or "Vacío", tocar = function() Atajos.editar(plugin, i) end }
    end
    Panel.abrir{ titulo = "¿Qué atajo quieres cambiar?", columnas = 5, items = items }
end

-- Los paneles de «Buscar», «Salir» y «Menú».
local function lanzar(accion)
    return function() Dispatcher:execute({ [accion] = true }) end
end

function Atajos.buscar(plugin)
    local items = { { icono = "lupa_libro", texto = "En mi biblioteca", tocar = lanzar("file_search") } }
    if plugin.ui.zlibrary then
        items[2] = { icono = "nube", texto = "En Z-library", tocar = lanzar("zlibrary_search") }
    end
    if not items[2] then return items[1].tocar() end
    Panel.abrir{ titulo = "¿Dónde buscas?", columnas = 2, items = items }
end

function Atajos.salir()
    Panel.abrir{ titulo = "Salir", columnas = 3, items = {
        { icono = "reiniciar", texto = "Reiniciar KOReader", tocar = lanzar("restart") },
        { icono = "salir", texto = "Salir de KOReader", tocar = lanzar("exit") },
        { icono = "apagar", texto = "Suspender", tocar = lanzar("suspend") },
    } }
end

function Atajos.mas(plugin)
    local items = {}
    for _, accion in ipairs{ "history", "favorites", "collections", "stats_calendar_view", "show_frontlight_dialog", "night_mode" } do
        for _, f in ipairs(FRECUENTES) do
            if f[1] == accion then items[#items + 1] = { icono = dibujoActual(accion, f[3]), texto = f[2], tocar = lanzar(accion) } end
        end
    end
    items[#items + 1] = { icono = "ordenar", texto = "Ordenar la cola", tocar = function()
        if plugin.pantalla then plugin.pantalla:ordenar() end
    end }
    items[#items + 1] = { icono = "en_cola", texto = "Libros a la vista", tocar = function()
        require("kozy.rejilla").elegirCola(plugin.settings, function() if plugin.pantalla then plugin.pantalla:recargar() end end)
    end }
    items[#items + 1] = { icono = "red", texto = "Elegir red Wi-Fi", tocar = lanzar("kozy_red") }
    items[#items + 1] = { icono = "lapiz", texto = "Editar la barra", tocar = function() Atajos.editarBarra(plugin) end }
    items[#items + 1] = { icono = "ajustes", texto = "Menú de KOReader", tocar = lanzar("show_menu") }
    Panel.abrir{ titulo = "Menú", columnas = 4, items = items }
end

-- La entrada del menú para cambiar el atajo `i` por cualquier acción.
function Atajos.menu(plugin, i)
    return {
        text_func = function()
            return "Atajo " .. i .. ": " .. (Atajos.aspecto(Atajos.leer(plugin)[i], plugin) or "vacío")
        end,
        sub_item_table_func = function()
            local atajo = util.tableDeepCopy(Atajos.leer(plugin)[i])
            atajo.accion = atajo.accion or {}
            local antes = accionDe(atajo)
            local caller = setmetatable({}, {
                __newindex = function(_, k) -- Dispatcher avisa así de cada cambio
                    if k ~= "updated" then return end
                    -- Una acción por botón: la recién elegida sustituye a la anterior.
                    for accion, valor in pairs(atajo.accion) do
                        if accion ~= "settings" and accion ~= antes then
                            atajo.accion, atajo.nombre, atajo.icono = { [accion] = valor }, nil, nil
                            break
                        end
                    end
                    antes = accionDe(atajo)
                    cambiar(plugin, function(lista) lista[i] = util.tableDeepCopy(atajo) end)
                end,
            })
            local menu = {}
            Dispatcher:addSubMenu(caller, menu, atajo, "accion")
            return menu
        end,
    }
end

return Atajos
