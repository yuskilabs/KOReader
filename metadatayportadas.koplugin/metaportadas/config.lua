--[[ Ajustes del plugin.

Las claves de los servicios se guardan con los mismos nombres que usaban las
versiones 1 y 2, para que nadie tenga que volver a escribirlas en el Kindle.
El resto vive en una única tabla: "metaportadas". ]]

local Config = {}

local TABLE_KEY = "metaportadas"

local SECRET_KEYS = {
    google = "metadata_google_api_key",
    hardcover = "metadata_hardcover_token",
    gemini = "metadata_gemini_api_key",
    brave = "metadata_brave_api_key",
}

local DEFAULTS = {
    mode = "auto",
    text_size = 18,
    rename = true,
}

Config.TEXT_SIZE_RANGE = { 14, 26 }

local function store()
    local t = G_reader_settings:readSetting(TABLE_KEY)
    if type(t) ~= "table" then
        t = {}
        G_reader_settings:saveSetting(TABLE_KEY, t)
    end
    return t
end

function Config.get(name)
    local value = store()[name]
    if value == nil then return DEFAULTS[name] end
    return value
end

function Config.set(name, value)
    local t = store()
    t[name] = value
    G_reader_settings:saveSetting(TABLE_KEY, t)
end

-- Claves de API -------------------------------------------------------------

function Config.secret(service)
    local value = G_reader_settings:readSetting(SECRET_KEYS[service])
    value = type(value) == "string" and value:gsub("%s+", "") or ""
    -- Hardcover entrega el token con "Bearer" delante; al copiarlo entero, sobra.
    if service == "hardcover" then value = value:gsub("^[Bb]earer", "") end
    return value ~= "" and value or nil
end

function Config.setSecret(service, value)
    if type(value) == "string" and value:find("%S") then
        G_reader_settings:saveSetting(SECRET_KEYS[service], (value:match("^%s*(.-)%s*$")))
    else
        G_reader_settings:delSetting(SECRET_KEYS[service])
    end
end

-- Fuentes activas -----------------------------------------------------------

function Config.isSourceOn(id)
    local off = Config.get("sources_off")
    return not (off and off[id])
end

function Config.toggleSource(id)
    local off = Config.get("sources_off") or {}
    off[id] = not off[id] or nil
    Config.set("sources_off", off)
end

-- Nombres de saga corregidos a mano -------------------------------------------
-- Si el usuario cambia "Gentleman Bastard" por "Los Caballeros Bastardos", el
-- plugin lo recuerda para los demás libros de esa saga.

function Config.sagaAlias(original_key)
    local aliases = Config.get("sagas")
    return aliases and aliases[original_key]
end

function Config.setSagaAlias(original_key, name)
    if not original_key or original_key == "" then return end
    local aliases = Config.get("sagas") or {}
    aliases[original_key] = name
    Config.set("sagas", aliases)
end

function Config.wipe()
    G_reader_settings:delSetting(TABLE_KEY)
    for _, key in pairs(SECRET_KEYS) do G_reader_settings:delSetting(key) end
end

return Config
