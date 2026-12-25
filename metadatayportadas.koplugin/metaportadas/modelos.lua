--[[ Prueba todos los modelos de Gemini que admite la clave y deja elegir cuáles
usar y en qué orden. Se tocan en ese orden: el primero que se toca es el 1.º. ]]

local Gemini = require("metaportadas.gemini")
local InfoMessage = require("ui/widget/infomessage")
local Lista = require("metaportadas.ui.lista")
local NetworkMgr = require("ui/network/manager")
local Tareas = require("metaportadas.tareas")
local Texto = require("metaportadas.texto")
local UIManager = require("ui/uimanager")

local Modelos = {}

local function say(text, seconds)
    UIManager:show(InfoMessage:new{ text = text, timeout = seconds })
end

local function works(result)
    return result ~= nil and not result.err and result.spanish == true
end

local function describe(name, result)
    if not result then return "Sin probar" end
    if result.err then return "Falla: " .. result.err end
    local parts = { Texto.oneDecimal(result.seconds) .. " s" }
    if not result.spanish then parts[#parts + 1] = "no traduce bien" end
    parts[#parts + 1] = "Red Rising: " .. (result.saga or "sin saga")
    -- Los nombres "latest" son un alias: conviene saber de cuál.
    if result.version and result.version ~= name then parts[#parts + 1] = "es " .. result.version end
    return table.concat(parts, "  ·  ")
end

-- Primero los que funcionan, de más rápido a más lento; al final, los que fallan.
local function rank(result)
    if works(result) then return 1 end
    return result and not result.err and 2 or 3
end

local function sorted(names, results)
    local list = {}
    for i, name in ipairs(names) do
        list[i] = { name = name, rank = rank(results[name]), seconds = results[name] and results[name].seconds or math.huge }
    end
    table.sort(list, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.seconds ~= b.seconds then return a.seconds < b.seconds end
        return a.name < b.name
    end)
    for i, entry in ipairs(list) do list[i] = entry.name end
    return list
end

local function show(names, results)
    names = sorted(names, results)
    local order = {}
    for i, name in ipairs(Gemini.order()) do order[i] = name end

    local page
    local items = {}
    local function position(name)
        for i, chosen in ipairs(order) do
            if chosen == name then return i end
        end
    end
    local function update()
        for i, name in ipairs(names) do
            local place = position(name)
            items[i].title = (place and place .. ".º  " or "") .. name
        end
        if page then page:refresh() end
    end
    local function toggle(name)
        local place = position(name)
        if place then
            table.remove(order, place)
        elseif #order < Gemini.MAX_ORDER then
            order[#order + 1] = name
        else
            return say(("Como mucho %d. Toca uno de los elegidos para quitarlo."):format(Gemini.MAX_ORDER), 3)
        end
        update()
    end
    -- Los más rápidos, sin repetir un modelo por su alias.
    local function fastest()
        order = {}
        local seen = {}
        for _, name in ipairs(names) do
            local result = results[name]
            local version = result and result.version or name
            if works(result) and not seen[version] and #order < Gemini.MAX_ORDER then
                seen[version] = true
                order[#order + 1] = name
            end
        end
        update()
    end

    for i, name in ipairs(names) do
        items[i] = { detail = describe(name, results[name]), callback = function() toggle(name) end }
    end
    -- Un modelo elegido que Google ya no ofrece no se vería en la lista.
    for i = #order, 1, -1 do
        local offered = false
        for _, name in ipairs(names) do offered = offered or name == order[i] end
        if not offered then table.remove(order, i) end
    end
    update()

    page = Lista.Filas:new{
        title = "Modelos de Gemini",
        subtitle = "Tócalos en el orden en que quieras usarlos",
        items = items,
        close_callback = function() UIManager:close(page) end,
        actions = {
            { text = "Los más rápidos", callback = fastest },
            { text = "Quitar todos", callback = function() order = {}; update() end },
            { text = "Guardar", primary = true, callback = function()
                Gemini.setOrder(order)
                UIManager:close(page)
                say("Orden guardado:\n\n" .. table.concat(Gemini.order(), "\n"), 4)
            end },
        },
    }
    UIManager:show(page)
end

function Modelos.open()
    NetworkMgr:runWhenConnected(function()
        Tareas.run({ { id = "models", run = Gemini.models } }, "Consultando los modelos de tu clave…", function(done, errors)
            local names = done.models
            if not names then return say("No se han podido consultar los modelos de Gemini.\n\n" .. errors.models) end
            local jobs = {}
            for i, name in ipairs(names) do
                jobs[i] = { id = name, limit = Gemini.TEST_LIMIT, run = function() return Gemini.test(name) end }
            end
            Tareas.run(jobs, ("Probando %d modelos con un libro de ejemplo…\nPuede tardar un minuto."):format(#names),
                function(results, failures)
                    for name, err in pairs(failures) do results[name] = { seconds = Gemini.TEST_LIMIT, err = err } end
                    show(names, results)
                end,
                function(results) show(names, results) end,
                "Toca para ver los que ya hayan contestado.")
        end)
    end)
end

return Modelos
