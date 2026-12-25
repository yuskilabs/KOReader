-- Menú del plugin (Herramientas de búsqueda › Metadatos y Portadas).

local Actualizador = require("metaportadas.actualizador")
local Biblioteca = require("metaportadas.biblioteca")
local ButtonDialog = require("ui/widget/buttondialog")
local Config = require("metaportadas.config")
local Fuentes = require("metaportadas.fuentes")
local Gemini = require("metaportadas.gemini")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Sesion = require("metaportadas.sesion")
local Tareas = require("metaportadas.tareas")
local UIManager = require("ui/uimanager")

local Menu = {}

local KEYS = {
    { id = "gemini", name = "Gemini", hint = "Gratis en aistudio.google.com/apikey",
      use = "Limpia el título, busca el nombre español de la saga y traduce sinopsis y etiquetas." },
    { id = "hardcover", name = "Hardcover", hint = "En hardcover.app/account/api",
      use = "Necesaria para usar Hardcover: sagas, número de volumen y valoración." },
    { id = "google", name = "Google Books (recomendada)", hint = "En console.cloud.google.com, activando «Books API»",
      use = "Sin ella, Google rechaza ahora casi todas las búsquedas." },
    { id = "brave", name = "Brave Search", hint = "En api-dashboard.search.brave.com",
      use = "Añade hasta 9 portadas más encontradas en la web." },
}

local function say(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
end

local function editKey(key, menu)
    local dialog
    local function save(value)
        Config.setSecret(key.id, value)
        UIManager:close(dialog)
        if menu then menu:updateItems() end
    end
    dialog = InputDialog:new{
        title = "Clave de " .. key.name,
        description = key.use,
        input = Config.secret(key.id) or "",
        input_hint = key.hint,
        buttons = {{
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Borrar", callback = function() save(nil) end },
            { text = "Guardar", is_enter_default = true, callback = function() save(dialog:getInputText()) end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function sources()
    local items = {}
    for _, source in ipairs(Fuentes) do
        items[#items + 1] = {
            text_func = function()
                local locked = source.needs_key and not Config.secret(source.id)
                return source.name .. (source.has_covers and " (solo portadas)" or "")
                    .. (locked and " — falta la clave" or "")
            end,
            checked_func = function() return Config.isSourceOn(source.id) end,
            callback = function() Config.toggleSource(source.id) end,
        }
    end
    return items
end

local function keys()
    local items = {}
    for _, key in ipairs(KEYS) do
        items[#items + 1] = {
            text_func = function() return key.name .. (Config.secret(key.id) and "  ✓" or "") end,
            keep_menu_open = true,
            callback = function(menu) editKey(key, menu) end,
        }
    end
    return items
end

local function testGemini()
    require("ui/network/manager"):runWhenConnected(function()
        Tareas.run({ { id = "test", limit = Gemini.LIMIT, run = Gemini.test } }, "Probando Gemini…", function(done, errors)
            -- Sin caducidad, para poder leerlo o hacerle una foto.
            UIManager:show(InfoMessage:new{ text = done.test or "Gemini no ha respondido: " .. errors.test })
        end)
    end)
end

local function sagas()
    local items = {}
    for original, name in pairs(Config.get("sagas") or {}) do
        items[#items + 1] = {
            text = name .. "  ←  " .. original,
            keep_menu_open = true,
            callback = function(menu)
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = "¿Olvidar «" .. name .. "»?\n\nLa próxima vez se usará el nombre que den las fuentes.",
                    ok_text = "Olvidar",
                    cancel_text = "Cancelar",
                    ok_callback = function()
                        Config.setSagaAlias(original, nil)
                        if menu then menu:backToUpperMenu() end
                    end,
                })
            end,
        }
    end
    table.sort(items, function(a, b) return a.text < b.text end)
    if #items == 0 then
        items[1] = { text = "Aún no has corregido ninguna", enabled = false }
    end
    return items
end

local function askTextSize(menu)
    local SpinWidget = require("ui/widget/spinwidget")
    UIManager:show(SpinWidget:new{
        title_text = "Tamaño de letra de la sinopsis",
        value = Config.get("text_size"),
        value_min = Config.TEXT_SIZE_RANGE[1],
        value_max = Config.TEXT_SIZE_RANGE[2],
        ok_text = "Aceptar",
        callback = function(spin)
            Config.set("text_size", spin.value)
            if menu then menu:updateItems() end
        end,
    })
end

local function currentFolder()
    local ui = Biblioteca.ui()
    return ui and ui.file_chooser and ui.file_chooser.path
end

function Menu.folder(path)
    local books = Biblioteca.booksIn(path)
    if #books == 0 then return say("En esta carpeta no hay libros.") end
    local pending = {}
    for _, book in ipairs(books) do
        if not Biblioteca.isReviewed(book) then pending[#pending + 1] = book end
    end
    if #pending == #books then return Sesion.start(books) end

    -- Parte de la carpeta ya está hecha: que no haya que empezar de cero.
    local dialog
    local function option(text, list)
        return {{ text = text, enabled = #list > 0, callback = function()
            UIManager:close(dialog)
            Sesion.start(list)
        end }}
    end
    dialog = ButtonDialog:new{
        title = "Algunos libros de esta carpeta ya tienen metadatos aplicados",
        title_align = "center",
        buttons = {
            option(("Solo los pendientes (%d)"):format(#pending), pending),
            option(("Todos (%d)"):format(#books), books),
        },
    }
    UIManager:show(dialog)
end

local function selected()
    local ui = Biblioteca.ui()
    local list = {}
    for path in pairs(ui and ui.selected_files or {}) do
        if Biblioteca.isBook(path) then list[#list + 1] = path end
    end
    table.sort(list)
    return list
end

function Menu.items()
    return {
        {
            text = "Revisar los libros de esta carpeta",
            enabled_func = function() return currentFolder() ~= nil end,
            callback = function() Menu.folder(currentFolder()) end,
        },
        {
            text = "Revisar los libros seleccionados",
            enabled_func = function() return #selected() > 0 end,
            callback = function() Sesion.start(selected()) end,
            separator = true,
        },
        { text = "Fuentes", sub_item_table_func = sources },
        { text = "Claves de los servicios", sub_item_table_func = keys },
        {
            text = "Probar Gemini",
            enabled_func = Gemini.isReady,
            keep_menu_open = true,
            callback = testGemini,
        },
        { text = "Nombres de sagas corregidos", sub_item_table_func = sagas },
        {
            text_func = function() return "Tamaño de letra de la sinopsis: " .. Config.get("text_size") end,
            keep_menu_open = true,
            callback = askTextSize,
            separator = true,
        },
        {
            text_func = function() return "Buscar actualizaciones (tienes la " .. Actualizador.version() .. ")" end,
            keep_menu_open = true,
            callback = function() Actualizador.check() end,
        },
    }
end

return Menu
