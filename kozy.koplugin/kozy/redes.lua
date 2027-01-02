--[[ Elegir a qué red Wi-Fi conectarse.

Estando conectado, KOReader solo enseña en un Kindle la red en uso. Aquí se
pregunta directamente al sistema del Kindle por las que ve y las que ya conoce.
En otros aparatos se usa la lista de KOReader. ]]

local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")

local Redes = {}

local WIFID = "com.lab126.wifid"
local MAX_BUSCAR, MAX_CONECTAR = 20, 30 -- segundos
local POR_PAGINA = 8
local ocupado

-- El sistema del Kindle ----------------------------------------------------------

local function conLipc(modulo, abrir, hacer)
    local ok, lipc = pcall(require, modulo)
    if not ok then return nil end
    local bien, lipc_handle = pcall(abrir, lipc)
    if not bien or not lipc_handle then return nil end
    local hecho, valor = pcall(hacer, lipc_handle)
    pcall(lipc_handle.close, lipc_handle)
    if not hecho then
        logger.dbg("KOzy: el Wi-Fi del Kindle no responde:", valor)
        return nil
    end
    return valor
end

local function simple(hacer)
    return conLipc("liblipclua", function(lipc) return lipc.init("com.github.yuskilabs.kozy") end, hacer)
end

local function estado(propiedad)
    return simple(function(l) return l:get_string_property(WIFID, propiedad) end)
end

local function tabla(propiedad)
    return conLipc("libopenlipclua", function(lipc) return lipc.open_no_name() end, function(l)
        local pregunta = l:new_hasharray()
        local ok, respuesta = pcall(l.access_hash_property, l, WIFID, propiedad, pregunta)
        local lista = ok and respuesta and respuesta:to_table()
        if ok and respuesta then respuesta:destroy() end
        pregunta:destroy()
        return lista or nil
    end) or {}
end

-- La lista -----------------------------------------------------------------------

local function segura(red) return (red.tipo or ""):find("WPA") or (red.tipo or ""):find("WEP") end

-- Una por nombre, con la mejor señal: la conectada, las que se ven y las guardadas que no.
local function ordenar(vistas, guardadas, actual)
    local por_nombre, lista = {}, {}
    local function poner(red)
        local ya = por_nombre[red.ssid]
        if not ya then
            por_nombre[red.ssid] = red
            lista[#lista + 1] = red
        else
            ya.senal = math.max(ya.senal, red.senal)
            ya.guardada = ya.guardada or red.guardada
        end
    end
    for _, red in ipairs(vistas) do poner(red) end
    local a_la_vista = #lista
    for _, ssid in ipairs(guardadas) do poner{ ssid = ssid, senal = -1, guardada = true } end
    for _, red in ipairs(lista) do red.conectada = red.ssid == actual end
    table.sort(lista, function(a, b)
        if a.conectada ~= b.conectada then return a.conectada end
        if a.senal ~= b.senal then return a.senal > b.senal end
        return a.ssid < b.ssid
    end)
    return lista, a_la_vista
end

local function conectadaAhora()
    if Device:isKindle() and estado("cmState") ~= "CONNECTED" then return nil end
    local red = NetworkMgr:isWifiOn() and NetworkMgr:getCurrentNetwork()
    return red and red.ssid ~= "" and red.ssid or nil
end

local function leerKindle()
    local vistas, guardadas = {}, {}
    for _, red in ipairs(tabla("scanList")) do
        if red.essid and red.essid ~= "" then
            vistas[#vistas + 1] = { ssid = red.essid, senal = tonumber(red.signal) or 0,
                tipo = red.key_mgmt, guardada = red.known == "yes" }
        end
    end
    for _, perfil in ipairs(tabla("profileData")) do
        if perfil.essid and perfil.essid ~= "" then guardadas[#guardadas + 1] = perfil.essid end
    end
    return vistas, guardadas
end

local function esperando(texto)
    local aviso = InfoMessage:new{ text = texto }
    UIManager:show(aviso)
    UIManager:forceRePaint()
    return function() UIManager:close(aviso) end
end

-- Busca sin bloquear la pantalla y llama a hecho(vistas, guardadas).
local function buscarKindle(hecho)
    local pasos, antes = 0, {}
    simple(function(l) l:set_string_property(WIFID, "scan", "") end)
    local function mirar()
        pasos = pasos + 1
        local vistas, guardadas = leerKindle()
        -- Al conectarse solo puede dejar de dar la lista: vale la más larga.
        if #vistas > #antes then antes = vistas end
        local fin = estado("scanState") == "idle" and (#antes > 0 or pasos >= 6)
        if fin or pasos >= MAX_BUSCAR then return hecho(antes, guardadas) end
        UIManager:scheduleIn(1, mirar)
    end
    UIManager:scheduleIn(1, mirar)
end

local function buscarOtros(hecho)
    local lista, err = NetworkMgr:getNetworkList()
    if not lista then
        logger.warn("KOzy: no hay lista de redes:", err)
        lista = {}
    end
    local vistas = {}
    for _, red in ipairs(lista) do
        if red.ssid then
            vistas[#vistas + 1] = { ssid = red.ssid, senal = red.signal_quality or 0, tipo = red.flags,
                guardada = red.password ~= nil, clave = red.password }
        end
    end
    hecho(vistas, {})
end

-- Conectarse ---------------------------------------------------------------------

local function intentar(red)
    if ocupado then return end
    ocupado = true
    local nombre = util.fixUtf8(red.ssid, "?")
    local cerrar = esperando("Conectando a «" .. nombre .. "»…")
    local function terminar(texto, segundos)
        ocupado = nil
        cerrar()
        UIManager:show(InfoMessage:new{ text = texto, timeout = segundos })
    end
    UIManager:nextTick(function()
        local ok, err = NetworkMgr:authenticateNetwork{ ssid = red.ssid, password = red.clave, flags = red.tipo or "" }
        if ok == false or ok == nil and err then return terminar("No se ha podido conectar a «" .. nombre .. "».") end
        if not Device:isKindle() then NetworkMgr:obtainIP() end
        local pasos = 0
        local function mirar()
            pasos = pasos + 1
            if conectadaAhora() == red.ssid and NetworkMgr:isConnected() then
                NetworkMgr.lease_ssid = red.ssid
                NetworkMgr:queryNetworkState()
                UIManager:broadcastEvent(Event:new("NetworkConnected"))
                return terminar("Conectado a «" .. nombre .. "».", 3)
            elseif pasos >= MAX_CONECTAR then
                return terminar("No se ha podido conectar a «" .. nombre .. "».\n\nPuede estar lejos o tener otra contraseña. "
                    .. "Para escribirla de nuevo, mantén pulsada la red en la lista.")
            end
            UIManager:scheduleIn(1, mirar)
        end
        UIManager:scheduleIn(1, mirar)
    end)
end

local function pedirClave(red)
    local dialog
    dialog = require("ui/widget/inputdialog"):new{
        title = "Contraseña de «" .. util.fixUtf8(red.ssid, "?") .. "»",
        input = "",
        buttons = { {
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Conectar", is_enter_default = true, callback = function()
                local clave = dialog:getInputText()
                if #clave < 8 then
                    UIManager:show(InfoMessage:new{ text = "La contraseña tiene al menos 8 caracteres.", timeout = 3 })
                    return
                end
                UIManager:close(dialog)
                red.clave = clave
                NetworkMgr:saveNetwork{ ssid = red.ssid, flags = red.tipo or "WPA", password = clave }
                intentar(red)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function conectar(red)
    if red.conectada then return end
    if red.guardada then return intentar(red) end
    local tipo = red.tipo or ""
    if tipo:find("EAP") or tipo:find("WEP") then
        UIManager:show(InfoMessage:new{ text = "Este tipo de red (con usuario o con una clave antigua) no se puede añadir desde aquí." })
    elseif segura(red) then
        pedirClave(red)
    else
        NetworkMgr:saveNetwork{ ssid = red.ssid, flags = "" }
        intentar(red)
    end
end

-- Lo que se ve ---------------------------------------------------------------------

local function describir(red)
    local detalle = red.conectada and "conectada"
        or red.senal < 0 and "guardada, ahora no se ve"
        or red.guardada and "guardada"
        or segura(red) and "pide contraseña" or "abierta"
    return util.fixUtf8(red.ssid, "?") .. "  ·  " .. detalle
end

local function mostrar(vistas, guardadas)
    local lista, a_la_vista = ordenar(vistas, guardadas, conectadaAhora())
    local dialog
    local function cerrar() UIManager:close(dialog) end
    local filas = {}
    for i, red in ipairs(lista) do
        filas[i] = { {
            text = describir(red), align = "left", font_bold = red.conectada or false,
            callback = function() cerrar() conectar(red) end,
            hold_callback = function()
                if not segura(red) and not red.guardada then return end
                cerrar()
                pedirClave(red)
            end,
        } }
    end
    -- El Kindle puede no dar la lista mientras está conectado.
    local corto = Device:isKindle() and a_la_vista <= 1
    filas[#filas + 1] = {
        { text = corto and "Desconectar y buscar" or "Buscar otra vez",
            callback = function() cerrar() Redes.elegir(corto) end },
        { text = "Cerrar", callback = cerrar },
    }
    dialog = ButtonDialog:new{
        title = #lista == 0 and "No se ha encontrado ninguna red" or "Elige una red Wi-Fi",
        title_align = "center", buttons = filas, rows_per_page = POR_PAGINA,
    }
    UIManager:show(dialog)
end

-- `reiniciar`: apaga y enciende el Wi-Fi antes de buscar.
function Redes.elegir(reiniciar)
    if ocupado or not Device:hasWifiToggle() then return end
    ocupado = true
    local cerrar = esperando("Buscando redes…")
    local function hecho(...)
        ocupado = nil
        cerrar()
        mostrar(...)
    end
    local function buscar()
        if Device:isKindle() then buscarKindle(hecho) else buscarOtros(hecho) end
    end
    local function encender()
        if Device:isKindle() then
            NetworkMgr:restoreWifiAsync() -- en un Kindle solo enciende la antena
            UIManager:scheduleIn(1, buscar)
        else
            buscar()
        end
    end
    UIManager:nextTick(function()
        if reiniciar then
            NetworkMgr:turnOffWifi(encender)
        elseif NetworkMgr:isWifiOn() then
            buscar()
        else
            encender()
        end
    end)
end

return Redes
