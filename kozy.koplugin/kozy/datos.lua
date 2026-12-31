--[[ Lo que se enseña del libro actual y de tu ritmo de lectura.

Todo sale de lo que KOReader ya guarda. Las bases de datos se abren en modo
lectura, se consultan y se cierran en el momento. ]]

local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local ReadHistory = require("readhistory")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Datos = {}

local function abrir(file)
    local doc = DocSettings:open(file)
    local summary = doc:readSetting("summary")
    local stats = doc:readSetting("stats")
    return {
        file = file,
        estado = summary and summary.status or "reading",
        avance = doc:readSetting("percent_finished") or 0,
        paginas = doc:readSetting("doc_pages") or (stats and stats.pages),
        md5 = doc:readSetting("partial_md5_checksum"),
    }
end

-- El último abierto; si ya está terminado, el último que quedó a medias.
function Datos.actual()
    ReadHistory:_read()
    local primero
    local mirados = 0
    for _, item in ipairs(ReadHistory.hist) do
        if mirados >= 10 then break end
        if lfs.attributes(item.file, "mode") == "file" then
            mirados = mirados + 1
            local libro = abrir(item.file)
            if libro.estado == "reading" then return libro end
            primero = primero or libro
        end
    end
    return primero
end

local function dia(atras)
    local t = os.date("*t")
    return os.time{ year = t.year, month = t.month, day = t.day - atras, hour = 0 }
end

-- Rellena libro.ritmo (segundos por página) y libro.leido (segundos), y devuelve
-- { semana = {7 días, hoy el último}, total =, racha = }.
function Datos.estadisticas(libro)
    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if lfs.attributes(path, "mode") ~= "file" then return end
    local ok, db = pcall(SQ3.open, path, "ro")
    if not ok then return end
    local salida
    local bien, err = pcall(function()
        db:set_busy_timeout(300)
        if libro and libro.md5 then
            local stmt = db:prepare("SELECT total_read_time, total_read_pages FROM book WHERE md5 = ? ORDER BY last_open DESC LIMIT 1;")
            local row = stmt:bind(libro.md5):step()
            if row then
                local tiempo, paginas = tonumber(row[1]) or 0, tonumber(row[2]) or 0
                libro.leido = tiempo
                if paginas >= 5 and tiempo > 0 then libro.ritmo = tiempo / paginas end
            end
            stmt:close()
        end
        local semana, total = {}, 0
        local sumar = db:prepare("SELECT sum(duration) FROM page_stat_data WHERE start_time >= ? AND start_time < ?;")
        for i = 6, 0, -1 do
            local row = sumar:reset():bind(dia(i), dia(i - 1)):step()
            local segundos = row and tonumber(row[1]) or 0
            semana[#semana + 1] = segundos
            total = total + segundos
        end
        sumar:close()
        -- Hacia atrás, día a día, hasta el primero sin leer. Hoy no la rompe.
        local hay = db:prepare("SELECT 1 FROM page_stat_data WHERE start_time >= ? AND start_time < ? LIMIT 1;")
        local racha, i = 0, 0
        while i < 2000 do
            local leido = hay:reset():bind(dia(i), dia(i - 1)):step() ~= nil
            if leido then racha = racha + 1 elseif i > 0 then break end
            i = i + 1
        end
        hay:close()
        salida = { semana = semana, total = total, racha = racha }
    end)
    db:close()
    if not bien then logger.warn("KOzy: no se han podido leer las estadísticas:", err) end
    return salida
end

function Datos.tiempo(segundos)
    local minutos = math.floor(segundos / 60 + 0.5)
    if minutos < 60 then return minutos .. " min" end
    local horas, resto = math.floor(minutos / 60), minutos % 60
    if resto == 0 or horas >= 20 then return horas .. " h" end
    return horas .. " h " .. resto .. " min"
end

local DIAS = { "domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado" }
local MESES = { "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
    "septiembre", "octubre", "noviembre", "diciembre" }
local LETRAS = { "D", "L", "M", "X", "J", "V", "S" }

function Datos.fecha()
    local t = os.date("*t")
    local nombre = DIAS[t.wday]
    nombre = nombre:sub(1, 1):upper() .. nombre:sub(2)
    return nombre .. ", " .. t.day .. " de " .. MESES[t.month]
end

function Datos.letra(atras)
    return LETRAS[(os.date("*t").wday - 1 - atras) % 7 + 1]
end

return Datos
