--[[ Peticiones HTTP. Se usa siempre desde un proceso aparte (ver tareas.lua),
así que puede permitirse esperar y reintentar: al salir del reposo, el WiFi
del Kindle tarda unos segundos en funcionar aunque ya figure como conectado. ]]

local ffiUtil = require("ffi/util")
local http = require("socket.http")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")

local Red = {}

local AGENT = "Mozilla/5.0 (Linux; KOReader) KOzy"
local WAITS = { 1, 2, 4 } -- segundos entre intentos

local function isTemporary(code)
    local n = tonumber(code)
    if not n then return true end -- fallo de conexión: DNS, tiempo agotado, TLS…
    return n == 429 or n == 500 or n == 502 or n == 503 or n == 504
end

local function explain(code)
    local n = tonumber(code)
    if n == 401 or n == 403 then return "la clave no es válida o no tiene permiso (" .. n .. ")" end
    if n == 429 then return "demasiadas peticiones seguidas (429)" end
    if n then return "error " .. n end
    if code == "timeout" or code == "wantread" or code == "sink timeout" then return "no ha respondido a tiempo" end
    return "sin conexión (" .. tostring(code) .. ")"
end

-- Una petición. new_sink() crea el destino de los datos en cada intento. Con
-- options.private no se siguen redirecciones: la clave iría a otro servidor.
-- options.tries limita los intentos; options.retry es otro código que merece reintento.
local function perform(options, new_sink)
    local last_code
    local tries = math.min(options.tries or #WAITS + 1, #WAITS + 1)
    for attempt = 1, tries do
        local request_headers = {
            ["User-Agent"] = AGENT,
            ["Accept-Encoding"] = "identity",
        }
        for name, value in pairs(options.headers or {}) do request_headers[name] = value end
        if options.body then request_headers["Content-Length"] = tostring(#options.body) end

        local block, total = options.block or 10, options.total or 25
        socketutil:set_timeout(block, total)
        local ok, code = pcall(function()
            return socket.skip(1, http.request{
                url = options.url,
                method = options.body and "POST" or "GET",
                headers = request_headers,
                source = options.body and ltn12.source.string(options.body) or nil,
                sink = new_sink(),
                redirect = not options.private,
            })
        end)
        socketutil:reset_timeout()

        if ok and tonumber(code) == 200 then return true end
        last_code = code
        if not (isTemporary(code) or code == options.retry) or attempt >= tries then break end
        ffiUtil.sleep(WAITS[attempt])
    end
    return nil, explain(last_code), tonumber(last_code)
end

-- Devuelve el cuerpo como texto, o nil + motivo + código HTTP.
function Red.text(options)
    local chunks
    local ok, err, code = perform(options, function()
        chunks = {}
        return socketutil.table_sink(chunks)
    end)
    if not ok then return nil, err, code end
    return table.concat(chunks)
end

-- Descarga a un archivo.
function Red.file(options, path)
    local ok, err, code = perform(options, function()
        return socketutil.file_sink(assert(io.open(path, "wb")))
    end)
    if not ok then
        os.remove(path)
        return nil, err, code
    end
    return true
end

return Red
