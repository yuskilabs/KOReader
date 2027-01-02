--[[ KOzy: una pantalla de inicio que se dibuja al abrirla y se cierra al leer.

No deja relojes, temporizadores ni consultas en marcha. Este archivo es lo único
que se carga siempre; el resto se carga la primera vez que se ve la pantalla. ]]

local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local KOzy = WidgetContainer:extend{
    is_doc_only = false,
}

-- Compartidos entre el explorador y el lector: se abren una vez por sesión.
local settings

function KOzy:init()
    settings = settings or LuaSettings:open(DataStorage:getSettingsDir() .. "/kozy.lua")
    self.settings = settings
    require("kozy.gestos").poner(settings)
    Dispatcher:registerAction("kozy", {
        category = "none", event = "MostrarKOzy", title = "KOzy: pantalla de inicio", general = true,
    })
    Dispatcher:registerAction("kozy_red", {
        category = "none", event = "KOzyRed", title = "KOzy: elegir red Wi-Fi", general = true,
    })
    for accion, a in pairs{ kozy_buscar = { "KOzyBuscar", "buscar" }, kozy_salir = { "KOzySalir", "salir" }, kozy_mas = { "KOzyMas", "menú" } } do
        Dispatcher:registerAction(accion, {
            category = "none", event = a[1], title = "KOzy: " .. a[2], filemanager = true,
        })
    end
    self.ui.menu:registerToMainMenu(self)
    if self.ui.document then -- dentro de un libro, solo las barras de lectura
        self.lectura = require("kozy.lectura").poner(self.ui, settings)
        require("kozy.rapido").poner(self)
        return
    end
    self:addFileButton()

    -- Seleccionar varios libros se hace en el explorador: se abre en esa misma carpeta.
    local fm = self.ui
    local seleccionar = fm.onToggleSelectMode
    fm.onToggleSelectMode = function(...)
        local ruta = self.biblioteca and self.biblioteca.ruta
        self:hide()
        if ruta and ruta ~= fm.file_chooser.path then fm.file_chooser:changeToPath(ruta) end
        return seleccionar(...)
    end

    if self:isHome() and not self.ui.selected_files then
        -- El explorador queda debajo, ya en la carpeta principal, para que
        -- «Biblioteca» se abra al momento y no cargue dos carpetas.
        local home = G_reader_settings:readSetting("home_dir")
        if home and require("libs/libkoreader-lfs").attributes(home, "mode") == "directory" then
            fm.root_path = home
            fm.focused_file = nil
        end
        fm.onHome = function() return self:onMostrarKOzy() end
        self.pendiente = true
    end
end

-- KOReader acaba de poner el explorador y aún no lo ha dibujado: la pantalla
-- se coloca encima y así no llega a verse.
function KOzy:onShow()
    if self.pendiente then
        self.pendiente = nil
        self:show()
    end
end

function KOzy:isHome()
    return self.settings:nilOrTrue("al_iniciar")
end

function KOzy:show()
    if self.pantalla or not require("apps/filemanager/filemanager").instance then return end
    local Screen = require("device").screen
    if Screen:getWidth() > Screen:getHeight() then return end -- pensada para vertical
    local Pantalla = require("kozy.pantalla")
    self.pantalla = Pantalla:new{ plugin = self, ui = self.ui, settings = self.settings }
    UIManager:show(self.pantalla, "flashui")
    if self.biblioteca then UIManager:close(self.biblioteca) end
    self:seguirCambios()
end

-- Tu carpeta principal; si ya no está, la que tenga abierta el explorador.
function KOzy:raiz()
    local home = G_reader_settings:readSetting("home_dir")
    if home and require("libs/libkoreader-lfs").attributes(home, "mode") == "directory" then return home end
    return self.ui.file_chooser.path
end

function KOzy:hide()
    if self.pantalla then
        local pantalla = self.pantalla
        self.pantalla = nil
        UIManager:close(pantalla)
    end
    if self.biblioteca then UIManager:close(self.biblioteca) end
end

-- El mismo gesto sirve para ir y volver: desde la pantalla abre la biblioteca.
function KOzy:onMostrarKOzy()
    if self.ui.document then
        self.ui:handleEvent(require("ui/event"):new("Home"))
    elseif self.pantalla then
        self:showLibrary()
    else
        self:show()
    end
    return true
end

function KOzy:showLibrary()
    if self.biblioteca then return end
    local Biblioteca = require("kozy.biblioteca")
    local biblioteca = Biblioteca:new{ plugin = self, ui = self.ui, raiz = self:raiz() }
    UIManager:show(biblioteca, "ui")
    self:hide()
    self.biblioteca = biblioteca
    self:seguirCambios()
end

-- El menú de un libro avisa al explorador de sus cambios: que lleguen también aquí.
function KOzy:seguirCambios()
    local chooser = self.ui.file_chooser
    if not chooser.kozy then
        chooser.kozy = true
        local refrescar = chooser.refreshPath
        chooser.refreshPath = function(...)
            refrescar(...)
            if self.biblioteca then self.biblioteca:recargar() end
            if self.pantalla then self.pantalla:recargar() end
        end
    end
end

function KOzy:showHome()
    self:show()
    if self.biblioteca then UIManager:close(self.biblioteca) end -- en horizontal no hay inicio
end

function KOzy:onKOzyBuscar() require("kozy.atajos").buscar(self) return true end
function KOzy:onKOzyRed() require("kozy.redes").elegir() return true end
function KOzy:onKOzySalir() require("kozy.atajos").salir(self) return true end
function KOzy:onKOzyMas() require("kozy.atajos").mas(self) return true end

function KOzy:openBook(file)
    -- Se cierra sola con onShowingReader, para que la biblioteca no se asome.
    require("apps/filemanager/filemanagerutil").openFile(self.ui, file)
end

-- Si algo abre un libro o cambia de carpeta, la pantalla se aparta.
function KOzy:onShowingReader()
    self:hide()
    require("kozy.apertura")(self.settings)
end
function KOzy:onCloseWidget()
    self.lectura = nil
    self:hide()
end
function KOzy:onPathChanged() self:hide() end
function KOzy:onSetDimensions() self:hide() end

function KOzy:onResume()
    if self.pantalla then self.pantalla:onDespertar() end
    if self.lectura then self.lectura:empezarSesion() end
end

-- Los iconos siguen al Wi-Fi, la luz, el modo noche y el cargador.
function KOzy:actualizarEstado()
    if self.pantalla or self.lectura or self.rapido then
        UIManager:nextTick(function()
            if self.pantalla then self.pantalla:actualizarEstado() end
            if self.lectura then self.lectura:actualizarEstado() end
            if self.rapido then self.rapido:recargar() end
        end)
    end
end
KOzy.onNetworkConnecting = KOzy.actualizarEstado
KOzy.onNetworkConnected = KOzy.actualizarEstado
KOzy.onNetworkDisconnected = KOzy.actualizarEstado
KOzy.onFrontlightStateChanged = KOzy.actualizarEstado
KOzy.onToggleNightMode = KOzy.actualizarEstado
KOzy.onSetNightMode = KOzy.actualizarEstado
KOzy.onCharging = KOzy.actualizarEstado
KOzy.onNotCharging = KOzy.actualizarEstado

function KOzy:avisar(texto)
    local Notification = require("ui/widget/notification")
    Notification:notify(texto, Notification.SOURCE_ALWAYS_SHOW)
end

-- Ordena los libros por saga; si de alguno no se sabe, antes mira dentro.
function KOzy:ordenarLote(libros, vigente, hecho)
    local Sagas = require("kozy.sagas")
    local files = Sagas.desconocidos(libros)
    local px = require("kozy.lienzo").medida
    local r = require("kozy.rejilla").biblioteca(self.settings)
    if #files > 0 then self:avisar("Mirando el orden de los libros…") end
    require("kozy.portadas").aprender(files, px(r.w), px(r.h), vigente, function()
        Sagas.ordenar(libros)
        hecho()
    end)
end

function KOzy:anadirLote(files)
    local n = require("kozy.cola").anadirVarios(self.settings, files)
    self:avisar(n == 0 and "Ya estaban en la cola" or n == 1 and "1 libro añadido a la cola" or n .. " libros añadidos a la cola")
end

function KOzy:menuAspecto()
    local Biblioteca = require("kozy.biblioteca")
    local items = {}
    for i, a in ipairs(Biblioteca.ASPECTO) do
        items[i] = {
            text = a[2],
            checked_func = function() return self.settings:nilOrTrue(a[1]) end,
            callback = function()
                if self.biblioteca then return self.biblioteca:cambiarAspecto(a[1]) end
                self.settings:saveSetting(a[1], not self.settings:nilOrTrue(a[1]))
                self.settings:flush()
                if self.pantalla then self.pantalla:recargar() end
            end,
        }
    end
    return { text = "Etiquetas y lomo de las portadas", sub_item_table = items }
end

-- Botón al mantener pulsada una carpeta: sus libros, a la cola.
function KOzy:folderButton(dir)
    local Cola = require("kozy.cola")
    local libros = Cola.pendientes(self.settings, require("kozy.sagas").libros((dir:gsub("/+$", ""))))
    if #libros == 0 then return end
    return {{
        text = #libros == 1 and "Añadir su libro a la cola de KOzy" or "Añadir sus " .. #libros .. " libros a la cola de KOzy",
        callback = function()
            local dialog = UIManager:getTopmostVisibleWidget()
            if dialog then UIManager:close(dialog) end
            self:ordenarLote(libros, function() return true end, function()
                local files = {}
                for i, libro in ipairs(libros) do files[i] = libro.path end
                self:anadirLote(files)
                if self.pantalla then self.pantalla:recargar() end
            end)
        end,
    }}
end

-- Botón al mantener pulsado un libro o una carpeta en la biblioteca.
function KOzy:addFileButton()
    self.ui:addFileDialogButtons("kozy", function(file, is_file)
        if not is_file then return self:folderButton(file) end
        if not require("document/documentregistry"):hasProvider(file) then return end
        local Cola = require("kozy.cola")
        local queued = Cola.posicion(self.settings, file)
        return {{
            text = queued and "Quitar de la cola de KOzy" or "Añadir a la cola de KOzy",
            callback = function()
                local dialog = UIManager:getTopmostVisibleWidget()
                if dialog then UIManager:close(dialog) end
                if queued then
                    Cola.quitar(self.settings, file)
                else
                    Cola.anadir(self.settings, file)
                end
                self:avisar(queued and "Quitado de la cola" or "Añadido a la cola")
                if self.pantalla then self.pantalla:recargar() end
            end,
        }}
    end)
end

-- Las barras de arriba y abajo al leer.
function KOzy:menuLectura()
    return {
        text = "Barras de lectura",
        help_text = "Al leer, arriba salen la hora, el tiempo de esta sesión, el capítulo, la batería y el Wi-Fi si está conectado; abajo, el avance del libro con sus capítulos y las páginas.\n\nNo se muestran mientras Bookends esté activo, ni en PDF o cómics.",
        checked_func = function() return self.settings:nilOrTrue("lectura") end,
        callback = function()
            self.settings:saveSetting("lectura", not self.settings:nilOrTrue("lectura"))
            self.settings:flush()
            if self.lectura then
                UIManager:setDirty(self.ui.dialog, "ui")
                if self.settings:isTrue("lectura") and self.lectura:ocupada() then
                    self:avisar("Desactiva Bookends para verlas")
                end
            end
        end,
    }
end

-- Gestos para cerrar ventanas en todo KOReader.
function KOzy:menuGesto(clave, texto, ayuda)
    return {
        text = texto, help_text = ayuda,
        checked_func = function() return self.settings:nilOrTrue(clave) end,
        callback = function()
            self.settings:saveSetting(clave, not self.settings:nilOrTrue(clave))
            self.settings:flush()
        end,
    }
end

function KOzy:addToMainMenu(menu_items)
    if self.ui.document then
        menu_items.kozy = {
            text = "KOzy (al leer)",
            sorting_hint = "tools",
            sub_item_table_func = function()
                local Atajos = require("kozy.atajos")
                local items = { self:menuLectura(), {
                    text = "Accesos rápidos en el menú",
                    help_text = "La primera pestaña del menú de arriba: el libro y seis accesos. Mantén pulsado uno para cambiarlo.",
                    checked_func = function() return self.settings:nilOrTrue("rapido") end,
                    callback = function()
                        self.settings:saveSetting("rapido", not self.settings:nilOrTrue("rapido"))
                        self.settings:flush()
                    end,
                    separator = true,
                } }
                for i = 1, Atajos.total_lectura do items[#items + 1] = Atajos.menu(self, i) end
                return items
            end,
        }
        return
    end
    menu_items.kozy = {
        text = "KOzy (pantalla de inicio)",
        sorting_hint = "tools",
        sub_item_table_func = function()
            local Atajos = require("kozy.atajos")
            local Rejilla = require("kozy.rejilla")
            local items = {
                {
                    text = "Abrir KOzy",
                    callback = function() UIManager:nextTick(function() self:show() end) end,
                },
                {
                    text = "Usar como pantalla de inicio",
                    help_text = "Aparece al abrir KOReader y al cerrar un libro. El cambio se nota la próxima vez que se abra la biblioteca.",
                    checked_func = function() return self:isHome() end,
                    callback = function()
                        self.settings:saveSetting("al_iniciar", not self:isHome())
                        self.settings:flush()
                    end,
                },
                self:menuLectura(),
                self:menuGesto("cerrar_deslizando", "Deslizar hacia abajo para cerrar",
                    "Empieza en la parte alta de la pantalla. Cierra la ventana que esté encima, en todo KOReader; nunca el libro ni el inicio. En la biblioteca de KOzy vuelve al inicio."),
                self:menuGesto("toque_virtual", "Deslizar en diagonal para tocar la X",
                    "Para pantallas que no responden en la esquina superior derecha. Desde la parte alta, en diagonal hacia abajo: a la izquierda toca la X; a la derecha, el icono de al lado. No actúa sobre la página de un libro."),
                {
                    text_func = function()
                        local r = Rejilla.biblioteca(self.settings)
                        return "Biblioteca: " .. r.columnas .. " columnas × " .. r.filas .. " filas"
                    end,
                    keep_menu_open = true,
                    callback = function(menu)
                        Rejilla.elegirBiblioteca(self.settings, function()
                            if self.biblioteca then self.biblioteca:cambiarRejilla() end
                            menu:updateItems()
                        end)
                    end,
                },
                self:menuAspecto(),
                {
                    text = "Portada a pantalla completa al abrir un libro",
                    help_text = "Sale mientras KOReader abre el libro, en lugar del aviso «Abriendo archivo». No tarda más.",
                    checked_func = function() return self.settings:nilOrTrue("portada_al_abrir") end,
                    callback = function()
                        self.settings:saveSetting("portada_al_abrir", not self.settings:nilOrTrue("portada_al_abrir"))
                        self.settings:flush()
                    end,
                },
                {
                    text_func = function() return "Libros a la vista en la cola: " .. Rejilla.cola(self.settings).columnas end,
                    keep_menu_open = true,
                    callback = function(menu)
                        Rejilla.elegirCola(self.settings, function()
                            if self.pantalla then self.pantalla:recargar() end
                            menu:updateItems()
                        end)
                    end,
                },
                {
                    text = "Elegir red Wi-Fi",
                    callback = function() self:onKOzyRed() end,
                },
                {
                    text = "Completar la cola sola",
                    help_text = "Rellena los huecos con el siguiente de la saga y los últimos libros añadidos sin empezar.",
                    checked_func = function() return self.settings:nilOrTrue("completar") end,
                    callback = function()
                        self.settings:saveSetting("completar", not self.settings:nilOrTrue("completar"))
                        self.settings:flush()
                        if self.pantalla then self.pantalla:recargar() end
                    end,
                },
                {
                    text = "Volver a sugerir los libros descartados",
                    enabled_func = function() return next(self.settings:readSetting("descartados") or {}) ~= nil end,
                    callback = function()
                        self.settings:delSetting("descartados")
                        self.settings:flush()
                        if self.pantalla then self.pantalla:recargar() end
                    end,
                    separator = true,
                },
            }
            for i = 1, Atajos.total do
                items[#items + 1] = Atajos.menu(self, i)
            end
            items[#items].separator = true
            items[#items + 1] = {
                text = "Preparar todas las portadas",
                help_text = "Hazlo una vez, con el Kindle enchufado: después la biblioteca se abre sin esperar a las portadas. Si añades muchos libros, puedes repetirlo.",
                keep_menu_open = true,
                callback = function()
                    require("kozy.preparar")(self:raiz(), self.settings)
                end,
            }
            items[#items + 1] = {
                text = "Buscar actualizaciones",
                keep_menu_open = true,
                callback = function() require("kozy.actualizador").check() end,
            }
            return items
        end,
    }
end

return KOzy
