--[[ Metadatos y Portadas, un plugin para KOReader de Yuski Labs.
Aquí solo se engancha a KOReader; el trabajo empieza en metaportadas/sesion.lua. ]]

local Biblioteca = require("metaportadas.biblioteca")
local Menu = require("metaportadas.menu")
local Sesion = require("metaportadas.sesion")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local MetadatosYPortadas = WidgetContainer:extend{
    name = "metadatayportadas",
}

local ROW_BOOK, ROW_FOLDER = "metadatayportadas_libro", "metadatayportadas_carpeta"

-- Cierra el menú del archivo (en el explorador, el historial, las colecciones…).
local function closeFileDialog()
    local ui = Biblioteca.ui()
    for _, owner in ipairs{ ui and ui.file_chooser or false, ui and ui.history or false,
                            ui and ui.collections or false, ui and ui.filesearcher or false } do
        for _, holder in ipairs{ owner or {}, owner and owner.booklist_menu or {} } do
            if holder.file_dialog then
                UIManager:close(holder.file_dialog)
                holder.file_dialog = nil
            end
        end
    end
end

function MetadatosYPortadas:init()
    self.ui.menu:registerToMainMenu(self)
    if not self.ui.addFileDialogButtons then return end -- dentro de un libro no hay lista

    self.ui:addFileDialogButtons(ROW_BOOK, function(path, is_file)
        if not is_file or not Biblioteca.isBook(path) then return end
        return {{
            text = "Metadatos y portada",
            callback = function()
                closeFileDialog()
                Sesion.start{ path }
            end,
        }}
    end)
    self.ui:addFileDialogButtons(ROW_FOLDER, function(path, is_file)
        if is_file or not path then return end
        return {{
            text = "Metadatos y portadas de la carpeta",
            callback = function()
                closeFileDialog()
                Menu.folder(path)
            end,
        }}
    end)
end

function MetadatosYPortadas:addToMainMenu(menu_items) -- luacheck: ignore 212
    menu_items.metadatayportadas = {
        text = "Metadatos y Portadas",
        sorting_hint = "search",
        sub_item_table_func = Menu.items,
    }
end

function MetadatosYPortadas:stopPlugin()
    if self.ui and self.ui.removeFileDialogButtons then
        self.ui:removeFileDialogButtons(ROW_BOOK)
        self.ui:removeFileDialogButtons(ROW_FOLDER)
    end
end

-- KOReader lo llama si se pide borrar los ajustes del plugin.
function MetadatosYPortadas:deletePluginSettings() -- luacheck: ignore 212
    require("metaportadas.config").wipe()
end

return MetadatosYPortadas
