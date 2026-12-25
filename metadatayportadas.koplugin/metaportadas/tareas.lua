--[[ Ejecuta trabajos lentos (red, sobre todo) en procesos aparte y a la vez.

La pantalla no se congela: el usuario puede tocar el aviso para cancelar, y
consultar cuatro fuentes tarda lo que tarda la más lenta, no la suma. ]]

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local buffer = require("string.buffer")
local ffiUtil = require("ffi/util")
local logger = require("logger")

local Tareas = {}

local MAX_AT_ONCE = 5
local POLL_SECONDS = 0.15
local TIMEOUT_SECONDS = 90

-- Ejecuta fn y empaqueta lo que devuelva: { ok, valor, error }
local function guarded(fn)
    local ok, value, err = pcall(fn)
    if not ok then return { false, nil, tostring(value) } end
    return { value ~= nil, value, err }
end

-- Recoge un proceso ya cancelado para que no quede zombi.
local function reap(pid, fd)
    local function try()
        if fd and ffiUtil.getNonBlockingReadSize(fd) ~= 0 then
            ffiUtil.readAllFromFD(fd)
            fd = nil
        end
        if ffiUtil.isSubProcessDone(pid) then
            if fd then ffiUtil.readAllFromFD(fd) end
        else
            UIManager:scheduleIn(1, try)
        end
    end
    try()
end

--[[ jobs: lista de { id = "...", run = function() return valor | nil, error end }
Con limit = segundos, el trabajo se corta antes que los demás.
Cada "run" debe devolver solo datos (textos, números, tablas), porque el
resultado viaja entre procesos.

Al terminar llama a on_done(values, errors), dos tablas indexadas por id.
Si el usuario toca el aviso, para todo y llama a on_cancel(values) con lo que ya
hubiera llegado; hint explica qué pasará entonces. ]]
function Tareas.run(jobs, message, on_done, on_cancel, hint)
    local values, errors = {}, {}
    local waiting, active = {}, {}
    for i, job in ipairs(jobs) do waiting[i] = job end

    local notice
    local finished = false
    local poll

    local function finish(callback, ...)
        if finished then return end
        finished = true
        UIManager:unschedule(poll)
        for _, a in ipairs(active) do
            ffiUtil.terminateSubProcess(a.pid)
            reap(a.pid, a.fd)
        end
        if notice then
            notice.dismiss_callback = nil
            UIManager:close(notice)
            UIManager:forceRePaint()
        end
        if callback then callback(...) end
    end

    local function store(job, packed)
        if packed and packed[1] then
            values[job.id] = packed[2]
        else
            errors[job.id] = packed and packed[3] or "sin respuesta"
            logger.warn("Metadatos y Portadas:", job.id, errors[job.id])
        end
    end

    local function start(job)
        local pid, fd = ffiUtil.runInSubProcess(function(_pid, write_fd)
            local ok, data = pcall(buffer.encode, guarded(job.run))
            if not ok then data = buffer.encode({ false, nil, tostring(data) }) end
            ffiUtil.writeToFD(write_fd, data, true)
        end, true)
        if pid then
            table.insert(active, { job = job, pid = pid, fd = fd, started = os.time() })
        else
            -- Sin memoria para otro proceso: se hace aquí mismo.
            store(job, guarded(job.run))
        end
    end

    poll = function()
        for i = #active, 1, -1 do
            local a = active[i]
            local done = ffiUtil.isSubProcessDone(a.pid)
            if ffiUtil.getNonBlockingReadSize(a.fd) ~= 0 then
                local ok, packed = pcall(buffer.decode, ffiUtil.readAllFromFD(a.fd))
                store(a.job, ok and packed or nil)
                if not done then reap(a.pid) end
                table.remove(active, i)
            elseif done then
                ffiUtil.readAllFromFD(a.fd)
                store(a.job, nil)
                table.remove(active, i)
            elseif os.time() - a.started > (a.job.limit or TIMEOUT_SECONDS) then
                ffiUtil.terminateSubProcess(a.pid)
                reap(a.pid, a.fd)
                store(a.job, { false, nil, "tiempo agotado" })
                table.remove(active, i)
            end
        end
        while #active < MAX_AT_ONCE and #waiting > 0 do
            start(table.remove(waiting, 1))
        end
        if #active == 0 and #waiting == 0 then
            finish(on_done, values, errors)
        else
            UIManager:scheduleIn(POLL_SECONDS, poll)
        end
    end

    if message then
        notice = InfoMessage:new{
            flush_events_on_show = true, -- que un doble toque no lo cierre
            text = message .. "\n\n" .. (hint or "Toca para cancelar."),
            dismiss_callback = function()
                notice = nil
                -- El aviso se está cerrando: lo siguiente se hace cuando acabe.
                finish(on_cancel and function() UIManager:nextTick(function() on_cancel(values) end) end)
            end,
        }
        UIManager:show(notice)
        UIManager:forceRePaint()
    end
    UIManager:nextTick(poll)
end

return Tareas
