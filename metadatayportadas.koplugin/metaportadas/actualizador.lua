--[[ Actualiza el plugin desde su repositorio de GitHub.

Publicar una versión es subir los cambios a la rama principal con un número
mayor en _meta.lua. Aquí se descarga, se comprueba en una carpeta aparte y
solo entonces sustituye a la instalada: si algo falla, no se toca nada. ]]

local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Red = require("metaportadas.red")
local Tareas = require("metaportadas.tareas")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")

local Actualizador = {
    raw = "https://raw.githubusercontent.com/yuskilabs/KOReader/main/",
    zip = "https://codeload.github.com/yuskilabs/KOReader/zip/refs/heads/main",
}

local FOLDER = "metadatayportadas.koplugin"
local HERE = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

local function installed()
    return ffiUtil.realpath(HERE .. "/..")
end

-- Lee el número como texto: nada de lo descargado se ejecuta aquí.
local function readVersion(code)
    return code and code:match('version%s*=%s*"([%d.]+)"')
end

local function versionIn(folder)
    local file = io.open(folder .. "/_meta.lua", "r")
    if not file then return nil end
    local code = file:read("*a")
    file:close()
    return readVersion(code)
end

function Actualizador.version()
    return versionIn(installed()) or "?"
end

-- Compara número a número: 3.10.0 es posterior a 3.9.2.
function Actualizador.isNewer(candidate, current)
    local a, b = candidate:gmatch("%d+"), current:gmatch("%d+")
    while true do
        local x, y = a(), b()
        if not x and not y then return false end
        x, y = tonumber(x or 0), tonumber(y or 0)
        if x ~= y then return x > y end
    end
end

-- Lee la versión publicada y sus novedades (primer apartado del registro).
local function lookUp()
    local meta, err = Red.text{ url = Actualizador.raw .. FOLDER .. "/_meta.lua" }
    if not meta then return nil, err end
    local version = readVersion(meta)
    if not version then return nil, "GitHub no ha devuelto una versión" end
    local log = Red.text{ url = Actualizador.raw .. FOLDER .. "/CHANGELOG.md" }
    local news = log and ("\n" .. log .. "\n## "):match("\n## [^\n]*\n(.-)\n## ") or ""
    return { version = version, news = news:match("^%s*(.-)%s*$") }
end

local function remove(folder)
    if lfs.attributes(folder, "mode") then ffiUtil.purgeDir(folder) end
end

local function checkCode(folder)
    for name in lfs.dir(folder) do
        local path = folder .. "/" .. name
        if name ~= "." and name ~= ".." then
            if lfs.attributes(path, "mode") == "directory" then
                checkCode(path)
            elseif name:match("%.lua$") then
                assert(loadfile(path))
            end
        end
    end
end

-- Extrae la carpeta del plugin del zip (que lo trae todo dentro de "KOReader-main/").
-- No se usa la función de KOReader porque ha ido cambiando de sitio y de nombre.
local function extract(zip_path, target)
    local has_archiver, Archiver = pcall(require, "ffi/archiver")
    if not has_archiver then -- KOReader anterior a 2025.08
        assert(require("device"):unpackArchive(zip_path, target, true))
        return
    end
    local reader = Archiver.Reader:new()
    assert(reader:open(zip_path), "el archivo descargado está dañado")
    local wanted = {}
    for entry in reader:iterate() do
        local path = entry.path:match("^[^/]+/(.+)$")
        if path and path:sub(1, #FOLDER + 1) == FOLDER .. "/" and entry.mode ~= "directory" then
            -- Un enlace simbólico podría escribir fuera de la carpeta.
            assert(entry.mode == "file", "el archivo descargado contiene enlaces")
            wanted[#wanted + 1] = { from = entry.path, to = target .. "/" .. path }
        end
    end
    local failure = reader.err
    for _, item in ipairs(wanted) do
        if failure then break end
        if not reader:extractToPath(item.from, item.to) then failure = reader.err or "no se ha podido extraer" end
    end
    reader:close()
    if failure then error("el archivo descargado está dañado: " .. tostring(failure), 0) end
end

-- Sustituye la versión instalada por la del zip. Lanza un error si no puede.
function Actualizador.install(zip_path, version)
    local current = installed()
    -- Estos nombres no acaban en ".koplugin": KOReader no los cargaría.
    local fresh, old = current .. ".nueva", current .. ".anterior"
    remove(fresh)
    local ok, err = pcall(function()
        lfs.mkdir(fresh)
        extract(zip_path, fresh)
        local folder = fresh .. "/" .. FOLDER
        assert(versionIn(folder) == version, "la descarga no contiene la versión " .. version)
        checkCode(folder)
        remove(old)
        assert(os.rename(current, old))
        local moved, reason = os.rename(folder, current)
        if not moved then
            os.rename(old, current)
            error(reason)
        end
    end)
    pcall(remove, fresh)
    if not ok then error(err, 0) end
    pcall(remove, old)
end

local function say(text, seconds)
    UIManager:show(InfoMessage:new{ text = text, timeout = seconds })
end

local function download(release)
    local path = DataStorage:getDataDir() .. "/cache/" .. FOLDER .. ".zip"
    Tareas.run({
        { id = "zip", run = function()
            return Red.file({ url = Actualizador.zip, block = 20, total = 80 }, path)
        end },
    }, "Descargando la versión " .. release.version .. "…", function(_, errors)
        local ok, err = not errors.zip, errors.zip
        if ok then ok, err = pcall(Actualizador.install, path, release.version) end
        os.remove(path)
        if not ok then
            return say("No se ha podido actualizar; sigues con la versión que tenías.\n\n" .. tostring(err))
        end
        UIManager:askForRestart("Metadatos y Portadas " .. release.version
            .. " ya está instalado. Reinicia KOReader para usarlo.")
    end)
end

function Actualizador.check()
    NetworkMgr:runWhenConnected(function()
        Tareas.run({ { id = "version", run = lookUp } }, "Buscando actualizaciones…", function(done, errors)
            local release = done.version
            if not release then
                return say("No se ha podido comprobar si hay actualizaciones.\n\n" .. errors.version)
            end
            local current = Actualizador.version()
            if not Actualizador.isNewer(release.version, current) then
                return say("Ya tienes la última versión (" .. current .. ").", 4)
            end
            UIManager:show(ConfirmBox:new{
                text = ("Hay una versión nueva: %s\nTienes la %s.\n\n%s"):format(release.version, current, release.news),
                ok_text = "Actualizar",
                cancel_text = "Ahora no",
                ok_callback = function() download(release) end,
            })
        end)
    end)
end

return Actualizador
