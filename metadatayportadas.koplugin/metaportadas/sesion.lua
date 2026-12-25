--[[ Lleva un libro (o varios seguidos) desde la búsqueda hasta que se aplica:

  pregunta → buscar en paralelo → completar → ficha → aplicar

Hay tres modos:
  auto     se monta la mejor ficha y se enseña directamente
  pasos    primero se eligen los datos, luego la sinopsis y luego la portada
  portada  solo se cambia la portada ]]

local Agrupar = require("metaportadas.agrupar")
local Biblioteca = require("metaportadas.biblioteca")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Config = require("metaportadas.config")
local Ficha = require("metaportadas.ui.ficha")
local Fuentes = require("metaportadas.fuentes")
local Galeria = require("metaportadas.ui.galeria")
local Gemini = require("metaportadas.gemini")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Libro = require("metaportadas.libro")
local Lista = require("metaportadas.ui.lista")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local Portadas = require("metaportadas.portadas")
local Tareas = require("metaportadas.tareas")
local Texto = require("metaportadas.texto")
local Traductor = require("metaportadas.traductor")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local socket = require("socket")

local Sesion = {}
Sesion.__index = Sesion

local MODES = {
    { id = "auto", name = "Automático" },
    { id = "pasos", name = "Paso a paso" },
    { id = "portada", name = "Portada" },
}

local function toast(text, seconds)
    UIManager:show(InfoMessage:new{ text = text, timeout = seconds or 3 })
end

-- files: rutas de los libros. Con más de una, se recorren en orden.
function Sesion.start(files)
    local self = setmetatable({
        files = files,
        position = 1,
        applied = 0,
        problems = {},
        mode = Config.get("mode"),
        wanted = { data = true, synopsis = true, cover = true, rename = Config.get("rename") },
    }, Sesion)
    Portadas.clean()
    Portadas.prepare()
    self.query = Biblioteca.suggestQuery(files[1])
    self:ask()
end

function Sesion:file()
    return self.files[self.position]
end

function Sesion:isBatch()
    return #self.files > 1
end

-- "Libro 3 de 12" delante de los títulos cuando son varios.
function Sesion:heading(text)
    if not self:isBatch() then return text end
    return ("%s  ·  %d de %d"):format(text, self.position, #self.files)
end

-- Solo hay una pantalla del plugin abierta a la vez.
function Sesion:show(page)
    if self.page then UIManager:close(self.page) end
    self.page = page
    if page then UIManager:show(page) end
end

function Sesion:finish()
    self:show(nil)
    Portadas.clean()
    local ui = Biblioteca.ui()
    if ui and ui.selected_files and ui.onToggleSelectMode then ui:onToggleSelectMode(true) end
    if self:isBatch() then
        local text = ("Terminado: %d de %d libros actualizados."):format(self.applied, #self.files)
        if #self.problems > 0 then
            UIManager:show(InfoMessage:new{ text = text .. "\n\nCon problemas:\n" .. table.concat(self.problems, "\n") })
        else
            toast(text)
        end
    end
end

function Sesion:nextBook()
    self:show(nil)
    if self.position >= #self.files then return self:finish() end
    self.position = self.position + 1
    self.groups, self.book = nil, nil
    Portadas.clean()
    Portadas.prepare()
    self.query = Biblioteca.suggestQuery(self:file())
    self:search()
end

-- Salir de un libro: con varios en cola se pregunta si es solo este o todos.
function Sesion:leave()
    if not self:isBatch() then return self:finish() end
    local dialog
    local function option(text, action)
        return {{ text = text, callback = function()
            UIManager:close(dialog)
            action()
        end }}
    end
    -- Sin ninguna pantalla debajo no habría forma de seguir: se vuelve a preguntar.
    local function stay()
        if not self.page then self:ask() end
    end
    dialog = ButtonDialog:new{
        title = ("Libro %d de %d: ¿qué quieres hacer?"):format(self.position, #self.files),
        title_align = "center",
        buttons = {
            option("Saltar solo este libro", function() self:nextBook() end),
            option("Terminar aquí", function() self:finish() end),
            option("Seguir con este", stay),
        },
        tap_close_callback = stay,
    }
    UIManager:show(dialog)
end

-- 1. Pregunta -----------------------------------------------------------------

-- typing: abrir ya el teclado. Al empezar no hace falta, porque la búsqueda
-- propuesta suele valer; basta tocar el texto para que aparezca.
function Sesion:ask(typing)
    local dialog
    local function modeLabel(mode)
        return (mode.id == self.mode and "● " or "○ ") .. mode.name
    end
    local mode_row = {}
    for _, mode in ipairs(MODES) do
        table.insert(mode_row, {
            text = modeLabel(mode),
            id = "mode_" .. mode.id,
            callback = function()
                self.mode = mode.id
                Config.set("mode", mode.id)
                for _, other in ipairs(MODES) do
                    local button = dialog.button_table:getButtonById("mode_" .. other.id)
                    button:setText(modeLabel(other), button.width)
                    button:refresh()
                end
            end,
        })
    end
    dialog = InputDialog:new{
        title = self:heading("Buscar libro"),
        description = ffiUtil.basename(self:file()),
        input = self.query,
        input_hint = "Título y autor",
        buttons = {
            mode_row,
            {
                {
                    text = "Cancelar",
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        self:leave()
                    end,
                },
                {
                    text = "Buscar",
                    is_enter_default = true,
                    callback = function()
                        local text = Texto.trim(dialog:getInputText())
                        if text == "" then return end
                        self.query = text
                        UIManager:close(dialog)
                        self:search()
                    end,
                },
            },
        },
    }
    self:show(nil)
    UIManager:show(dialog)
    if typing or self.query == "" then dialog:onShowKeyboard() end
end

-- 2. Búsqueda en todas las fuentes ----------------------------------------------

-- Algo ha ido mal: explica qué y ofrece repetir o cambiar la búsqueda.
function Sesion:failed(text, retry)
    local dialog
    dialog = ButtonDialog:new{
        title = text,
        buttons = {
            {{ text = "Reintentar", callback = function() UIManager:close(dialog) retry() end }},
            {{ text = "Cambiar la búsqueda", callback = function() UIManager:close(dialog) self:ask(true) end }},
            {{ text = self:isBatch() and "Saltar o terminar" or "Cerrar", callback = function()
                UIManager:close(dialog)
                self:leave()
            end }},
        },
        dismissable = false,
    }
    UIManager:show(dialog)
    return dialog
end

-- Espera al wifi. Debajo del aviso de KOReader queda una pantalla propia, para
-- no perder la sesión si el usuario decide no activarlo o no llega a conectar.
function Sesion:whenConnected(callback)
    if NetworkMgr:isConnected() then return callback() end
    local waiting
    waiting = self:failed("No hay conexión wifi.", function()
        waiting = nil
        self:whenConnected(callback)
    end)
    NetworkMgr:runWhenConnected(function()
        if not waiting or not UIManager:isWidgetShown(waiting) then return end
        UIManager:close(waiting)
        waiting = nil
        callback()
    end)
end

function Sesion:search()
    local sources = Fuentes.forBooks()
    if #sources == 0 then
        toast("No hay ninguna fuente de libros activa. Actívala en Metadatos y Portadas › Fuentes.", 5)
        return self:finish()
    end
    self:whenConnected(function()
        local jobs, order = {}, {}
        for _, source in ipairs(sources) do
            order[#order + 1] = source.id
            jobs[#jobs + 1] = { id = source.id, run = function() return source.search(self.query) end }
        end
        Tareas.run(jobs, self:heading("Buscando…") .. "\n" .. self.query, function(found, errors)
            self.missing, self.errors = {}, errors
            local reasons = {}
            for _, id in ipairs(order) do
                if errors[id] then
                    table.insert(self.missing, Fuentes.name(id))
                    table.insert(reasons, Fuentes.name(id) .. ": " .. errors[id])
                end
            end
            self.found, self.order = found, order
            self.groups = Agrupar.group(found, order, self.query)
            if #self.groups == 0 then
                local text = #reasons == #order and "No se ha podido consultar ninguna fuente."
                    or "No se ha encontrado «" .. self.query .. "»."
                if #reasons > 0 then text = text .. "\n\n" .. table.concat(reasons, "\n") end
                return self:failed(text, function() self:search() end)
            end
            self:load(self.groups[1])
        end, function() self:ask() end)
    end)
end

-- 3. Completar la ficha elegida ---------------------------------------------------

function Sesion:load(group)
    self.group = group
    local jobs = {}
    for i, edition in ipairs(group.editions) do
        local source = Fuentes.get(edition.source)
        if source.complete and not edition.completed then
            jobs[#jobs + 1] = { id = i, run = function() return source.complete(edition) end }
        end
    end
    local brave = Fuentes.get("brave")
    if Fuentes.isUsable(brave) then
        local title = Texto.splitTitle(group.title)
        local text = title .. " " .. (group.author or "")
        jobs[#jobs + 1] = { id = "brave", run = function() return brave.covers(text) end }
    end
    Tareas.run(jobs, self:heading("Preparando la ficha…") .. "\n" .. group.title, function(done)
        for i in ipairs(group.editions) do
            if done[i] then
                done[i].completed = true
                group.editions[i] = done[i]
            end
        end
        self:polish(group, done.brave)
    end, function() self:backToResults() end)
end

function Sesion:polish(group, web_covers)
    local function ready(card)
        self.book = Libro.new(group.editions, card, web_covers)
        if self.mode == "portada" then
            self:chooseCover(function() self:leave() end)
        elseif self.mode == "pasos" then
            self:stepByStep()
        else
            self:fetchCover(function() self:showBook() end)
        end
    end
    self.gemini_error, self.spare_error = nil, nil
    if self.mode == "portada" then return ready(nil) end
    local options = Libro.pending(group.editions)
    local jobs = {}
    if Gemini.isReady() then
        jobs[#jobs + 1] = { id = "gemini", limit = Gemini.LIMIT, run = function() return Gemini.polish(group.editions, options) end }
    end
    if options.synopsis or options.tags or options.saga then
        jobs[#jobs + 1] = { id = "spare", limit = Traductor.LIMIT, run = function() return Traductor.card(options) end }
    end
    if #jobs == 0 then return ready(nil) end
    Tareas.run(jobs, self:heading("Revisando título, saga y sinopsis…"), function(done, errors)
        self.gemini_error = errors.gemini
        self.spare_error = errors.spare or (done.spare and done.spare.error)
        ready(Libro.mergeCards(done.gemini, done.spare))
    end, function(done)
        ready(Libro.mergeCards(done.gemini, done.spare))
    end, Gemini.isReady() and Gemini.HINT or "Toca para seguir sin traducir.")
end

-- Quién ha fallado, para decirlo en la ficha.
function Sesion:failures()
    local list = {}
    for _, name in ipairs(self.missing or {}) do list[#list + 1] = name end
    if self.gemini_error then list[#list + 1] = "Gemini, " .. self.gemini_error end
    -- El traductor solo importa si Gemini tampoco ha servido.
    if self.spare_error and (self.gemini_error or not Gemini.isReady()) then
        list[#list + 1] = "traductor, " .. self.spare_error
    end
    return list
end

-- Descarga la portada de cada fuente y se queda con la mejor. Las de la web, de
-- tres en tres, solo si las de las fuentes no sirven o son pequeñas.
function Sesion:fetchCover(continue, web_tried)
    local covers = self.book.covers
    local jobs, web_jobs = {}, {}
    for i, cover in ipairs(covers) do
        if not cover.file and not cover.failed then
            local list = cover.source == "brave" and web_jobs or jobs
            if cover.source ~= "brave" or #web_jobs < 3 then list[#list + 1] = Portadas.job(cover, i) end
        end
    end
    local best = Portadas.best(covers)
    if #jobs == 0 and not Portadas.isGood(best) and not (best and web_tried) then
        jobs, web_tried = web_jobs, true
    end
    if #jobs == 0 then
        self.book.cover = best
        return continue()
    end
    local function store(done, errors)
        for i, cover in ipairs(covers) do
            cover.file = done[i] or cover.file
            if errors[i] then cover.failed = true end
        end
    end
    Tareas.run(jobs, self:heading("Buscando la mejor portada…"), function(done, errors)
        store(done, errors)
        self:fetchCover(continue, web_tried)
    end, function(done)
        store(done, {})
        self.book.cover = Portadas.best(covers)
        continue()
    end, "Toca para seguir con lo que haya.")
end

-- 4. La ficha -----------------------------------------------------------------------

function Sesion:showBook()
    local book = self.book
    local data_choice = #book.editions > 1
    self:show(Ficha:new{
        title = self:heading("Ficha"),
        subtitle = ffiUtil.basename(self:file()),
        book = book,
        missing = self:failures(),
        menu_callback = function() self:showResults() end,
        close_callback = function() self:leave() end,
        on_cover = function() self:chooseCover() end,
        on_edit = function() self:edit() end,
        footer = {
            {
                { text = "Editar", callback = function() self:edit() end },
                { text = "Datos", enabled = data_choice, callback = function() self:chooseData() end },
                { text = "Sinopsis", enabled = book:hasSynopsisChoice(), callback = function() self:chooseSynopsis() end },
                { text = "Portada", enabled = #book.covers > 0, callback = function() self:chooseCover() end },
            },
            {
                { text = "Revisar y aplicar", primary = true, callback = function() self:confirm() end },
            },
        },
    })
end

function Sesion:stepByStep()
    self:chooseData(function()
        self:chooseSynopsis(function()
            self:chooseCover(function() self:showBook() end)
        end)
    end)
end

-- Al terminar cualquier elección se vuelve a la ficha, salvo que se esté yendo
-- paso a paso, que se sigue con el paso siguiente.
function Sesion:after(continue)
    if continue then continue() else self:showBook() end
end

function Sesion:chooseData(continue)
    local book = self.book
    if #book.editions < 2 then return self:after(continue) end
    local items = {}
    for _, edition in ipairs(book.editions) do
        local title, saga, volume = Texto.splitTitle(edition.title)
        saga, volume = edition.saga or saga, edition.volume or volume
        local lines = { title, table.concat(edition.authors, ", ") }
        if saga then lines[#lines + 1] = "Saga: " .. saga .. (volume and " · " .. Texto.volume(volume) or "") end
        local extra = {}
        if edition.pages then extra[#extra + 1] = edition.pages .. " páginas" end
        if edition.year then extra[#extra + 1] = edition.year end
        if edition.publisher then extra[#extra + 1] = edition.publisher end
        if #extra > 0 then lines[#lines + 1] = table.concat(extra, " · ") end
        items[#items + 1] = {
            heading = Fuentes.name(edition.source),
            text = table.concat(lines, "\n"),
            chosen = edition.source == book.data_from,
            callback = function()
                book:useData(edition)
                self:after(continue)
            end,
        }
    end
    self:show(Lista.Tarjetas:new{
        title = self:heading("¿De dónde tomo los datos?"),
        items = items,
        close_callback = function() self:showBookOrFetch() end,
    })
end

function Sesion:chooseSynopsis(continue)
    local book = self.book
    if not book:hasSynopsisChoice() then return self:after(continue) end
    local items = {}
    for _, edition in ipairs(book.editions) do
        if edition.synopsis then
            local spanish = Texto.isSpanish(edition.synopsis)
            items[#items + 1] = {
                heading = Fuentes.name(edition.source) .. (spanish and "" or " (en otro idioma)"),
                text = edition.synopsis,
                chosen = edition.source == book.synopsis_from,
                callback = function() self:useSynopsis(edition, spanish, continue) end,
            }
        end
    end
    self:show(Lista.Tarjetas:new{
        title = self:heading("¿Qué sinopsis prefieres?"),
        items = items,
        text_size = 16,
        close_callback = function() self:showBookOrFetch() end,
    })
end

function Sesion:useSynopsis(edition, spanish, continue)
    local function use(translated)
        self.book:useSynopsis(edition, translated)
        self:after(continue)
    end
    if spanish then return use(nil) end
    if edition.translated then return use(edition.translated) end
    local jobs = {
        { id = "spare", limit = Traductor.LIMIT, run = function() return Traductor.synopsis(edition.synopsis) end },
    }
    if Gemini.isReady() then
        jobs[#jobs + 1] = { id = "gemini", limit = Gemini.LIMIT, run = function() return Gemini.translate(edition.synopsis) end }
    end
    Tareas.run(jobs, "Traduciendo la sinopsis…", function(done, errors)
        edition.translated = done.gemini or done.spare
        if not edition.translated then toast("No se ha podido traducir: " .. (errors.gemini or errors.spare)) end
        use(edition.translated)
    end, function(done) use(done.gemini or done.spare) end)
end

-- Al cerrar un paso intermedio puede que aún no haya portada descargada.
function Sesion:showBookOrFetch()
    if self.book.cover then return self:showBook() end
    self:fetchCover(function() self:showBook() end)
end

-- Descarga las portadas que falten y abre la cuadrícula.
function Sesion:chooseCover(continue)
    local book = self.book
    local jobs = {}
    for i, cover in ipairs(book.covers) do
        if not cover.file then jobs[#jobs + 1] = Portadas.job(cover, i) end
    end
    local function back()
        if self.mode == "portada" then return self:leave() end
        self:showBookOrFetch()
    end
    local open
    open = function()
        local list = {}
        for _, cover in ipairs(book.covers) do
            if cover.file then list[#list + 1] = cover end
        end
        if #list == 0 then
            toast("No hay ninguna portada disponible para este libro.")
            if self.mode == "portada" then
                return self:failed("Ninguna fuente tiene portada de «" .. book.title .. "».",
                    function() self:search() end)
            end
            return self:after(continue)
        end
        self:show(Galeria:new{
            title = self:heading("Elige la portada"),
            subtitle = book.title,
            covers = list,
            current = book.cover,
            menu_callback = self.mode == "portada" and function() self:showResults(open) end or nil,
            close_callback = back,
            on_pick = function(cover)
                book.cover = cover
                if self.mode == "portada" then return self:apply{ cover = true } end
                self:after(continue)
            end,
        })
    end
    if #jobs == 0 then return open() end
    Tareas.run(jobs, self:heading("Descargando portadas…"), function(done, errors)
        for i, cover in ipairs(book.covers) do
            cover.file = done[i] or cover.file
            cover.failed = errors[i] ~= nil
        end
        open()
    end, back)
end

-- Corrección a mano de título, autor y saga.
function Sesion:edit()
    local book = self.book
    local dialog
    dialog = MultiInputDialog:new{
        title = "Editar la ficha",
        fields = {
            { description = "Título", text = book.title },
            { description = "Autor (si hay varios, separados por comas)", text = table.concat(book.authors, ", ") },
            { description = "Saga (vacío si no tiene)", text = book.saga or "" },
            { description = "Número en la saga", text = Texto.volume(book.volume) or "" },
        },
        buttons = {{
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Guardar", is_enter_default = true, callback = function()
                local fields = dialog:getFields()
                local title = Texto.line(fields[1])
                if not title then return toast("El título no puede quedar vacío.") end
                UIManager:close(dialog)
                book.title = title
                book.authors = {}
                for name in fields[2]:gmatch("[^,]+") do
                    table.insert(book.authors, Texto.line(name))
                end
                local saga = Texto.line(fields[3])
                if saga and saga ~= book.saga then
                    -- Los demás libros de la saga saldrán ya con este nombre.
                    Config.setSagaAlias(book.saga_key, saga)
                end
                book.saga = saga
                book.volume = saga and tonumber((fields[4]:gsub(",", "."))) or nil
                self:showBook()
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Resultados: los libros encontrados y, debajo, cada resultado por separado.
-- back: a dónde volver al cerrar la lista (por defecto, a la ficha).
-- all: enseñar también los libros que no se parecen a lo buscado.
function Sesion:showResults(back, all)
    local items = {}
    local related = {}
    for _, group in ipairs(self.groups) do
        if group.related or group == self.group then related[#related + 1] = group end
    end
    if #related == 0 then related = self.groups end
    local hidden = #self.groups - #related
    if hidden == 0 then all = true end
    local function add(group, detail)
        items[#items + 1] = {
            title = group.title,
            detail = detail,
            chosen = group == self.group,
            callback = function()
                self:show(nil)
                self:load(group)
            end,
        }
    end
    for _, group in ipairs(all and self.groups or related) do
        local names = {}
        for _, edition in ipairs(group.editions) do names[#names + 1] = Fuentes.name(edition.source) end
        add(group, (group.author or "Autor desconocido") .. "  ·  " .. table.concat(names, " + "))
    end
    local total = 0
    for _, id in ipairs(self.order) do total = total + #(self.found[id] or {}) end
    if not all then
        items[#items + 1] = {
            title = "Ver también otros libros (" .. hidden .. ")",
            detail = "No se parecen a lo que has buscado",
            callback = function() self:showResults(back, true) end,
        }
    elseif total > #self.groups then
        items[#items + 1] = { header = "Cada resultado por separado" }
        self.singles = self.singles_for == self.found and self.singles or {}
        self.singles_for = self.found
        local n = 0
        for _, id in ipairs(self.order) do
            for _, edition in ipairs(self.found[id] or {}) do
                n = n + 1
                self.singles[n] = self.singles[n]
                    or { editions = { edition }, title = edition.title, author = edition.authors[1] }
                local parts = { edition.authors[1] or "Autor desconocido", Fuentes.name(id) }
                if edition.year then parts[#parts + 1] = edition.year end
                add(self.singles[n], table.concat(parts, "  ·  "))
            end
        end
    end
    self:show(Lista.Filas:new{
        title = self:heading("Resultados"),
        subtitle = self.query,
        items = items,
        close_callback = function()
            if back then back() elseif self.book then self:showBook() else self:leave() end
        end,
        actions = {
            { text = "Cambiar la búsqueda", callback = function() self:ask(true) end },
        },
    })
end

function Sesion:backToResults()
    self.book = nil
    self:showResults()
end

-- 5. Aplicar --------------------------------------------------------------------------

function Sesion:confirm()
    local book, wanted = self.book, self.wanted
    local items = {}
    local function add(key, title, detail)
        items[#items + 1] = {
            title = title,
            detail = detail,
            on = wanted[key],
            toggle = function(on)
                wanted[key] = on
                if key == "rename" then Config.set("rename", on) end
            end,
        }
    end
    local data = { book.title }
    if #book.authors > 0 then data[#data + 1] = table.concat(book.authors, ", ") end
    if book.saga then data[#data + 1] = book:sagaText() end
    add("data", "Datos", table.concat(data, "  ·  "))
    if book.synopsis then add("synopsis", "Sinopsis", (book.synopsis:gsub("%s+", " "))) end
    if book.cover then
        local file = book.cover.file
        add("cover", "Portada", ("%s  ·  %d × %d"):format(Libro.coverLabel(book.cover), file.w, file.h))
    end
    local target, reason = Biblioteca.planRename(self:file(), book)
    if target then
        add("rename", "Cambiar el nombre del archivo",
            "Ahora: " .. ffiUtil.basename(self:file()) .. "\nNuevo: " .. ffiUtil.basename(target))
    end

    -- Un doble toque en la ficha no debe aplicar nada sin haberlo leído.
    local opened = socket.gettime()

    self:show(Lista.Casillas:new{
        title = self:heading("¿Qué quieres aplicar?"),
        subtitle = not target and "El archivo no se renombra: " .. reason or nil,
        items = items,
        close_callback = function() self:showBook() end,
        footer = {{
            { text = "Volver", callback = function() self:showBook() end },
            { text = "Aplicar", primary = true, weight = 2, callback = function()
                if socket.gettime() - opened < 0.7 then return end
                self:apply{
                    data = wanted.data,
                    synopsis = wanted.synopsis and book.synopsis ~= nil,
                    cover = wanted.cover and book.cover ~= nil,
                    rename = wanted.rename and target or nil,
                }
            end },
        }},
    })
end

function Sesion:apply(what)
    local book, path = self.book, self:file()
    local values, done, problems = {}, {}, {}
    local own_saga
    if what.data then
        values.title = book.title
        values.authors = #book.authors > 0 and table.concat(book.authors, "\n") or nil
        -- false borra una saga equivocada que hubiera de antes.
        values.series = book.saga or false
        values.series_index = book.saga and book.volume or false
        values.language = book.language
        values.keywords = #book.tags > 0 and table.concat(book.tags, "\n") or nil
        values.pages = book.pages
        local isbn = book.isbn or book.isbn10
        values.identifiers = isbn and "isbn:" .. isbn or nil
    end
    if what.synopsis then values.description = book.synopsis end
    if next(values) then
        local ok, saved = pcall(Biblioteca.saveProps, path, values)
        if ok and saved then
            if what.data then done[#done + 1] = "datos" end
            own_saga = what.data and not book.saga and Biblioteca.ownSaga(path) or nil
            local obstacle = own_saga and Biblioteca.sagaObstacle(path)
            if obstacle then
                problems[#problems + 1] = ("El archivo trae escrita la saga «%s» y no puedo quitarla: %s."):format(own_saga, obstacle)
                own_saga = nil
            end
            if what.synopsis then done[#done + 1] = "sinopsis" end
        else
            problems[#problems + 1] = "No se han podido guardar los datos."
        end
    end
    if what.cover then
        local ok, saved = pcall(Biblioteca.saveCover, path, book.cover.file.path)
        if ok and saved then
            done[#done + 1] = "portada"
        else
            problems[#problems + 1] = "No se ha podido guardar la portada."
        end
    end
    if what.rename then
        local ok, renamed, err = pcall(Biblioteca.rename, path, what.rename)
        if ok and renamed then
            done[#done + 1] = "nombre del archivo"
            self.files[self.position] = what.rename
        else
            problems[#problems + 1] = "No se ha podido renombrar: " .. tostring(ok and err or renamed)
        end
    end

    if #done == 0 and #problems == 0 then return toast("No has marcado nada para aplicar.") end
    if #done > 0 then
        self.applied = self.applied + 1
        Biblioteca.announce(self:file())
    end
    if own_saga then
        return self:offerSagaRemoval(own_saga, function(problem)
            if problem then problems[#problems + 1] = problem end
            self:report(path, done, problems)
        end)
    end
    self:report(path, done, problems)
end

-- El archivo trae una saga que el libro no tiene. KOReader la seguiría enseñando.
function Sesion:offerSagaRemoval(saga, continue)
    local path = self:file()
    UIManager:show(ConfirmBox:new{
        text = ("Este libro no tiene saga, pero el archivo trae escrita «%s».\n\n¿La quito del archivo?\n\n"):format(saga)
            .. "Solo se cambia ese dato. El original se guarda en koreader/metaportadas_originales.",
        ok_text = "Quitarla",
        cancel_text = "Dejarla",
        cancel_callback = function() UIManager:nextTick(continue) end,
        ok_callback = function()
            UIManager:nextTick(function()
                Tareas.run({ Biblioteca.sagaJob(path) }, "Quitando la saga del archivo…", function(done, errors)
                    local kept, err
                    if done.epub then
                        kept, err = Biblioteca.finishSagaJob(path)
                    else
                        Biblioteca.discardSagaJob(path)
                        err = errors.epub
                    end
                    Biblioteca.announce(path)
                    continue(not kept and "No se ha podido quitar la saga; el archivo sigue como estaba: " .. tostring(err) or nil)
                end, function()
                    Biblioteca.discardSagaJob(path)
                    continue()
                end)
            end)
        end,
    })
end

-- Fin de "apply": cuenta lo que ha pasado y sigue con el siguiente libro.
function Sesion:report(path, done, problems)
    if #problems > 0 then
        table.insert(self.problems, ffiUtil.basename(path) .. ": " .. table.concat(problems, " "))
        -- Se sigue al cerrar el aviso, para que no lo tape la búsqueda siguiente.
        UIManager:show(InfoMessage:new{
            text = table.concat(problems, "\n"),
            -- nextTick: dentro de este aviso, que se está cerrando, no se puede
            -- volver a dibujar la pantalla.
            dismiss_callback = function() UIManager:nextTick(function() self:nextBook() end) end,
        })
        return
    elseif not self:isBatch() then
        toast("Aplicado: " .. table.concat(done, ", ") .. ".", 2)
    end
    self:nextBook()
end

return Sesion
