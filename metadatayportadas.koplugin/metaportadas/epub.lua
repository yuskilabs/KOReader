--[[ Quita la saga escrita dentro de un EPUB. Es lo único del plugin que modifica
el archivo del libro, y solo si el usuario lo pide.

Un EPUB es un zip. No se vuelve a comprimir: se copia byte a byte y solo se
cambia el archivo .opf, el de los metadatos. Así el texto, las imágenes y las
posiciones de lectura no pueden variar. ]]

local bit = require("bit")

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

-- Índice del zip: { entries = { { name =, offset =, record = } … }, start =, tail = }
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
            offset = u32(index, pos + 42),
            record = index:sub(pos, pos + total - 1),
        }
        pos = pos + total
    end
    return { entries = entries, start = start, tail = last:sub(at) }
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

-- Escribe en target una copia de path sin la saga. Lanza un error si no puede.
local function rewrite(input, output, path)
    local index = readIndex(input)
    local opf = findOpf(path, index.entries)
    assert(u16(opf.record, 9) % 2 == 0, "está protegido")
    local content, removed = Epub.withoutSaga(extract(path, opf.name))
    assert(removed > 0, "no encuentro la saga en sus metadatos")
    local crc, size = p32(crc32(content)), p32(#content)

    local function write(data) assert(output:write(data)) end
    local ordered = {}
    for i, entry in ipairs(index.entries) do ordered[i] = entry end
    table.sort(ordered, function(a, b) return a.offset < b.offset end)

    local written = 0
    if ordered[1].offset > 0 then
        write(readAt(input, 0, ordered[1].offset))
        written = ordered[1].offset
    end
    for i, entry in ipairs(ordered) do
        local finish = ordered[i + 1] and ordered[i + 1].offset or index.start
        entry.moved = written
        if entry == opf then
            local header = readAt(input, entry.offset, 30)
            assert(header:sub(1, 4) == "PK\3\4", "el zip está dañado")
            -- Sin comprimir y sin datos extra; del original quedan la fecha y,
            -- de las opciones, si el nombre está en UTF-8.
            local flags = p16(bit.band(u16(header, 7), 0x800))
            local date = header:sub(11, 14)
            write("PK\3\4" .. p16(20) .. flags .. p16(0) .. date .. crc .. size .. size
                .. p16(#entry.name) .. p16(0) .. entry.name)
            write(content)
            written = written + 30 + #entry.name + #content
            local record = entry.record
            entry.record = record:sub(1, 6) .. p16(20) .. flags .. p16(0) .. date .. crc .. size .. size .. record:sub(29)
        else
            local at = entry.offset
            while at < finish do
                local step = math.min(CHUNK, finish - at)
                write(readAt(input, at, step))
                at = at + step
            end
            written = written + finish - entry.offset
        end
    end
    local start = written
    for _, entry in ipairs(index.entries) do
        write(entry.record:sub(1, 42) .. p32(entry.moved) .. entry.record:sub(47))
        written = written + #entry.record
    end
    write(index.tail:sub(1, 12) .. p32(written - start) .. p32(start) .. index.tail:sub(21))
    return opf.name, content, #index.entries
end

function Epub.removeSaga(path, target)
    local input = assert(io.open(path, "rb"))
    local output, reason = io.open(target, "wb")
    if not output then
        input:close()
        error(reason, 0)
    end
    local ok, name, content, count = pcall(rewrite, input, output, path)
    input:close()
    local closed = output:close()
    if ok then
        -- Se vuelve a leer lo escrito antes de darlo por bueno.
        ok, name = pcall(function()
            assert(closed, "no cabe en el dispositivo")
            local file = assert(io.open(target, "rb"))
            local fine, index = pcall(readIndex, file)
            file:close()
            assert(fine and #index.entries == count and extract(target, name) == content, "la copia no ha salido bien")
        end)
    end
    if not ok then
        os.remove(target)
        error(tostring(name):gsub("^[^:]*%.lua:%d+: ", ""), 0)
    end
    return true
end

return Epub
