--[[ Quita la saga escrita dentro de un EPUB. Es lo único del plugin que modifica
el archivo del libro, y solo si el usuario lo pide.

Un EPUB es un zip. No se vuelve a comprimir: se copia entero, byte a byte, y al
final se añaden el .opf nuevo (los metadatos) y un índice que apunta a él, como
hace cualquier programa al actualizar un zip. Así el texto y las imágenes no
pueden variar, y KOReader, que reconoce los libros por unas muestras de su
contenido, lo sigue viendo como el mismo: progreso, estadísticas y sincronización. ]]

local bit = require("bit")
local ffiUtil = require("ffi/util")

local Epub = {}

local CHUNK = 262144

-- Números del zip: little-endian, de 2 y 4 bytes.
local function u16(s, at)
    local a, b = s:byte(at, at + 1)
    return a + b * 256
end

local function u32(s, at)
    return u16(s, at) + u16(s, at + 2) * 65536
end

local function p16(n)
    return string.char(n % 256, math.floor(n / 256) % 256)
end

local function p32(n)
    return p16(n % 65536) .. p16(math.floor(n / 65536))
end

local crc_table
local function crc32(s)
    if not crc_table then
        crc_table = {}
        for i = 0, 255 do
            local c = i
            for _ = 1, 8 do
                c = bit.band(c, 1) == 1 and bit.bxor(bit.rshift(c, 1), 0xEDB88320) or bit.rshift(c, 1)
            end
            crc_table[i] = c
        end
    end
    local crc = 0xFFFFFFFF
    for i = 1, #s do
        crc = bit.bxor(bit.rshift(crc, 8), crc_table[bit.band(bit.bxor(crc, s:byte(i)), 0xFF)])
    end
    return bit.bnot(crc) % 4294967296
end

local function readAt(file, offset, size)
    assert(file:seek("set", offset))
    local data = size == 0 and "" or file:read(size)
    assert(data and #data == size, "el archivo está incompleto")
    return data
end

-- Índice del zip: { entries = { { name =, record = } … }, tail = }
local function readIndex(file)
    local size = file:seek("end")
    local reach = math.min(size, 65557) -- el comentario final mide 65535 como mucho
    local last = readAt(file, size - reach, reach)
    local at
    for i = #last - 21, 1, -1 do
        if last:sub(i, i + 3) == "PK\5\6" and i + 21 + u16(last, i + 20) == #last then
            at = i
            break
        end
    end
    assert(at, "no es un zip válido")
    local count, length, start = u16(last, at + 10), u32(last, at + 12), u32(last, at + 16)
    assert(u16(last, at + 4) == 0 and count == u16(last, at + 8) and count < 65535 and start < 4294967295
        and start + length == size - reach + at - 1, "tiene un formato de zip que no sé modificar")

    local index = readAt(file, start, length)
    local entries, pos = {}, 1
    for i = 1, count do
        assert(index:sub(pos, pos + 3) == "PK\1\2", "el índice del zip está dañado")
        local name_size = u16(index, pos + 28)
        local total = 46 + name_size + u16(index, pos + 30) + u16(index, pos + 32)
        entries[i] = {
            name = index:sub(pos + 46, pos + 45 + name_size),
            record = index:sub(pos, pos + total - 1),
        }
        pos = pos + total
    end
    return { entries = entries, tail = last:sub(at) }
end

-- Contenido de uno de los archivos del zip.
local function extract(path, name)
    local has_archiver, Archiver = pcall(require, "ffi/archiver")
    assert(has_archiver, "hace falta KOReader 2025.08 o posterior")
    local reader = Archiver.Reader:new()
    assert(reader:open(path), "no se puede abrir")
    local content
    for entry in reader:iterate() do
        if entry.path == name then
            content = reader:extractToMemory(entry.index)
            break
        end
    end
    reader:close()
    return assert(content, "no se puede leer " .. name)
end

local function findOpf(path, entries)
    local found = {}
    for _, entry in ipairs(entries) do
        if entry.name:lower():match("%.opf$") then found[#found + 1] = entry end
    end
    if #found > 1 then
        local main = extract(path, "META-INF/container.xml"):match("full%-path%s*=%s*[\"']([^\"']+)")
        for _, entry in ipairs(found) do
            if entry.name == main then return entry end
        end
    end
    return assert(#found == 1 and found[1], "no encuentro sus metadatos")
end

local function attribute(attributes, name)
    return (" " .. attributes):match("%s" .. name .. "%s*=%s*[\"']([^\"']*)[\"']")
end

-- Devuelve el .opf sin la saga y cuántas etiquetas se han quitado. La escriben
-- Calibre (<meta name="calibre:series">) y EPUB 3 (belongs-to-collection, con
-- otras etiquetas que se refieren a ella por su id).
function Epub.withoutSaga(opf)
    local removed, ids = 0, {}
    local function drop(test)
        local function check(tag, attributes)
            if tag:match("^[%w_%-]*:?meta$") and test(attributes) then
                removed = removed + 1
                return ""
            end
        end
        opf = opf:gsub("%s*<([%w_:%-]+)%s([^<>]*)/>", check)
        opf = opf:gsub("%s*<([%w_:%-]+)%s([^<>]*[^<>/])>[^<]*</%1%s*>", check)
    end
    drop(function(attributes)
        local name, property = attribute(attributes, "name"), attribute(attributes, "property")
        if property == "belongs-to-collection" then
            local id = attribute(attributes, "id")
            if id then ids["#" .. id] = true end
            return true
        end
        return name == "calibre:series" or name == "calibre:series_index"
    end)
    if next(ids) then
        drop(function(attributes) return ids[attribute(attributes, "refines") or ""] end)
    end
    return opf, removed
end

-- Escribe una copia de path sin la saga. Lanza un error si no puede.
local function rewrite(input, output, path)
    local index = readIndex(input)
    local opf = findOpf(path, index.entries)
    assert(u16(opf.record, 9) % 2 == 0, "está protegido")
    local content, removed = Epub.withoutSaga(extract(path, opf.name))
    assert(removed > 0, "no encuentro la saga en sus metadatos")

    local function write(data) assert(output:write(data)) end
    -- Del final antiguo se borra la marca: el motor de lectura de KOReader podría
    -- encontrarla antes que la nueva y seguir usando el índice viejo.
    local at, size = 0, input:seek("end")
    local mark = size - #index.tail
    while at < size do
        if at == mark then
            write("\0\0\0\0")
            at = at + 4
        end
        local step = math.min(CHUNK, (at < mark and mark or size) - at)
        write(readAt(input, at, step))
        at = at + step
    end

    -- El .opf nuevo, sin comprimir. Del original quedan la fecha y, de las
    -- opciones, si el nombre está en UTF-8.
    local crc, length = p32(crc32(content)), p32(#content)
    local flags = p16(bit.band(u16(opf.record, 9), 0x800))
    local date = opf.record:sub(13, 16)
    write("PK\3\4" .. p16(20) .. flags .. p16(0) .. date .. crc .. length .. length
        .. p16(#opf.name) .. p16(0) .. opf.name)
    write(content)
    opf.record = opf.record:sub(1, 6) .. p16(20) .. flags .. p16(0) .. date .. crc .. length .. length
        .. opf.record:sub(29, 42) .. p32(size) .. opf.record:sub(47)

    local start = size + 30 + #opf.name + #content
    local finish = start
    for _, entry in ipairs(index.entries) do
        write(entry.record)
        finish = finish + #entry.record
    end
    write(index.tail:sub(1, 12) .. p32(finish - start) .. p32(start) .. index.tail:sub(21))
    ffiUtil.fsyncOpenedFile(output) -- escrito de verdad, no solo en memoria
    return { name = opf.name, content = content, count = #index.entries, mark = mark }
end

-- Vuelve a leer lo escrito y lo compara con el original, byte a byte.
local function verify(input, target, new)
    local file = assert(io.open(target, "rb"))
    local ok, same = pcall(function()
        local at = 0
        while at < new.mark do
            local step = math.min(CHUNK, new.mark - at)
            if readAt(input, at, step) ~= readAt(file, at, step) then return false end
            at = at + step
        end
        return #readIndex(file).entries == new.count
    end)
    file:close()
    assert(ok and same and extract(target, new.name) == new.content, "la copia no ha salido bien")
end

function Epub.removeSaga(path, target)
    local input = assert(io.open(path, "rb"))
    local output, reason = io.open(target, "wb")
    if not output then
        input:close()
        error(reason, 0)
    end
    local ok, new = pcall(rewrite, input, output, path)
    local closed = output:close()
    if ok then
        ok, new = pcall(function()
            assert(closed, "no cabe en el dispositivo")
            verify(input, target, new)
        end)
    end
    input:close()
    if not ok then
        os.remove(target)
        error(tostring(new):gsub("^[^:]*%.lua:%d+: ", ""), 0)
    end
    return true
end

return Epub
