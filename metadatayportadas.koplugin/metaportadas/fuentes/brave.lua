-- Brave Search: solo portadas, cuando las demás fuentes no convencen.

local Config = require("metaportadas.config")
local Red = require("metaportadas.red")
local Texto = require("metaportadas.texto")

local Brave = {
    id = "brave",
    name = "Brave Search",
    referer = "https://search.brave.com/",
    has_covers = true,
    needs_key = true,
}

local IMAGES = "https://api.search.brave.com/res/v1/images/search"
local HOW_MANY = 9

-- Lista de { url = , alt = , site = }.
function Brave.covers(text)
    local data, err = Red.json{
        url = Red.url(IMAGES, {
            q = text .. " portada",
            count = HOW_MANY,
            country = "ES",
            search_lang = "es",
            safesearch = "strict", -- la API de imágenes solo admite "strict" u "off"
        }),
        private = true,
        headers = { ["X-Subscription-Token"] = Config.secret("brave") },
    }
    if not data then return nil, err end

    local list = {}
    for _, item in ipairs(type(data.results) == "table" and data.results or {}) do
        local original = type(item.properties) == "table" and Texto.line(item.properties.url)
        local copy = type(item.thumbnail) == "table" and Texto.line(item.thumbnail.src)
        local site = type(item.url) == "string" and item.url:match("^https?://w*%.?([^/]+)")
        if (original or copy) and #list < HOW_MANY then
            if original then original = original:gsub("^http:", "https:") end
            list[#list + 1] = { url = original or copy, alt = original and copy or nil, site = site }
        end
    end
    return list
end

return Brave
