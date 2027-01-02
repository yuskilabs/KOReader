--[[ Deja hechas todas las portadas de la biblioteca, de una vez y a mano.

Después, abrir una carpeta es solo leerlas. Se puede parar tocando el aviso:
lo que ya esté hecho se queda, y otro día sigue por donde iba. ]]

local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")

local Biblioteca = require("kozy.biblioteca")
local Portadas = require("kozy.portadas")
local Sagas = require("kozy.sagas")

local CADA = 5 -- segundos entre avisos: cada uno refresca la pantalla

-- `resto()` da las que se hayan sabido por el camino: las de las sagas nuevas.
local empezar
function empezar(pedidos, resto)
    local aviso, parado
    local hechas, ultimo = 0, os.time()
    local function quitar()
        if not aviso then return end
        aviso.dismiss_callback = nil
        UIManager:close(aviso)
        aviso = nil
    end
    local function avisar()
        quitar()
        aviso = InfoMessage:new{
            text = string.format("Preparando portadas: %d de %d.\n\nToca para parar.", hechas, #pedidos),
            dismiss_callback = function()
                aviso, parado = nil, true
                Sagas.guardar()
            end,
        }
        UIManager:show(aviso)
    end
    avisar()
    UIManager:nextTick(Portadas.preparar, pedidos, function(p)
        if p.saga then
            local ficha = Portadas.leer(p.file, p.w, p.h)
            if ficha then
                Sagas.apuntar(p.file, ficha.serie, ficha.serie_num)
                if ficha.bb then ficha.bb:free() end
            end
        end
        hechas = hechas + 1
        if hechas == #pedidos then
            Sagas.guardar()
            quitar()
            local mas = resto and resto() or {}
            if #mas > 0 then return empezar(mas) end
            UIManager:show(InfoMessage:new{ text = "Portadas listas." })
        elseif os.time() - ultimo >= CADA then
            ultimo = os.time()
            avisar()
        end
    end, function() return not parado end)
end

return function(raiz, settings)
    local function faltan() return Portadas.faltan(Biblioteca.portadas(raiz, settings)) end
    local pedidos = faltan()
    if #pedidos == 0 then
        UIManager:show(InfoMessage:new{ text = "Ya están todas las portadas preparadas." })
        return
    end
    UIManager:show(ConfirmBox:new{
        text = "Faltan " .. #pedidos .. " portadas por preparar, contando las pequeñas de las carpetas.\n\n"
            .. "Puede tardar varios minutos: mejor con el Kindle enchufado. Podrás parar cuando quieras.",
        ok_text = "Empezar",
        cancel_text = "Ahora no",
        ok_callback = function() empezar(pedidos, faltan) end,
    })
end
