--[[ Cerrar ventanas sin llegar a la X, que puede caer en una zona muerta del táctil.

Hacia abajo, desde la parte alta, cierra la ventana de encima. En diagonal hacia
abajo, toca por ti la X (izquierda) o el icono de al lado (derecha). Solo mira
los gestos cuando ocurren: no deja nada en marcha. ]]

local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local ZONA = 0.35 -- parte de la pantalla, desde arriba, donde empieza el gesto
local RECORRIDO = 0.10
local ESPERA = time.s(1) -- el gesto que abre una ventana no debe cerrarla
local TOQUES = {
    southwest = { 0.935, 0.038 },
    southeast = { 0.834, 0.039 },
}

local Gestos = {}
local ajustes
local abierta = 0

local function ventana()
    local pila = UIManager._window_stack
    for i = #pila, 1, -1 do
        if not pila[i].widget.toast then return pila[i].widget end
    end
end

local function instancia(modulo)
    local M = package.loaded[modulo]
    return M and M.instance
end

-- Como si tocaras su X. Devuelve false si prefiere atender ella el gesto.
local function cerrar(w)
    if w.dismissable == false then return true end -- espera una respuesta
    if w.onCloseDialog then
        w:onCloseDialog() -- un texto a medias: pregunta antes de perderlo
    elseif w.onClose then
        w:onClose()
    elseif w.dismiss_callback then
        if not w.onTapClose then return false end
        w:onTapClose()
    elseif not w:handleEvent(Event:new("Close")) and UIManager:isWidgetShown(w) then
        UIManager:close(w)
    end
    return true
end

local function atender(event, ges)
    local toque = TOQUES[ges.direction]
    if not toque and ges.direction ~= "south" then return end
    local alto = Screen:getHeight()
    if not ges.pos or ges.pos.y > alto * ZONA then return end
    local w = ventana()
    if not w or w == instancia("apps/reader/readerui") then return end

    if toque and ajustes:nilOrTrue("toque_virtual") then
        if w.name == "kozy_biblioteca" and ges.direction == "southwest" then return w:onClose() end
        UIManager:nextTick(function()
            UIManager:sendEvent(Event:new("Gesture", {
                ges = "tap", time = ges.time,
                pos = Geom:new{ x = math.floor(toque[1] * Screen:getWidth()), y = math.floor(toque[2] * alto), w = 0, h = 0 },
            }))
        end)
        return true
    end

    if ges.direction ~= "south" or not ajustes:nilOrTrue("cerrar_deslizando") then return end
    local fm = instancia("apps/filemanager/filemanager")
    if w == fm or fm and fm.bookshelf then return end
    if w.name == "kozy" then -- el inicio no se cierra: desde el borde abre el menú
        w.active_widgets[1]:handleEvent(event)
        return true
    end
    if (ges.distance or alto) < alto * RECORRIDO or time.now() - abierta < ESPERA then return end
    return cerrar(w)
end

-- Se pone una vez por sesión y sirve para el explorador, el lector y los demás plugins.
function Gestos.poner(settings)
    if ajustes then return end
    ajustes = settings
    local show, sendEvent = UIManager.show, UIManager.sendEvent
    UIManager.show = function(self, widget, ...)
        if widget and not widget.toast then abierta = time.now() end
        return show(self, widget, ...)
    end
    UIManager.sendEvent = function(self, event)
        if event and event.handler == "onGesture" then
            local ges = event.args[1]
            if ges and ges.ges == "swipe" and atender(event, ges) then return end
        end
        return sendEvent(self, event)
    end
end

return Gestos
