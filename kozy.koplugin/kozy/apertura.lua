--[[ La portada, a pantalla completa, mientras KOReader abre el libro.

Ocupa el sitio del aviso «Abriendo archivo…»: se dibuja una vez, igual que él,
y la página del libro la sustituye. No añade esperas. ]]

local ImageWidget = require("ui/widget/imagewidget")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local Lienzo = require("kozy.lienzo")
local Portadas = require("kozy.portadas")

local Apertura = Lienzo:extend{
    name = "kozy_apertura",
    covers_fullscreen = true,
}

function Apertura:init()
    self:preparar()
    local bb = Portadas.completa(self.file, self.ancho, self.alto)
    if bb then
        self:poner(ImageWidget:new{ image = bb, image_disposable = true }, 0, 0)
        return
    end
    -- Sin portada: el título, centrado.
    local m = self:px(120)
    local titulo = self:parrafo{ Portadas.provisional(self.file).titulo, n = 56, letra = "tfont",
        w = self.ancho - 2 * m, h = self:px(600), centro = true }
    self:poner(titulo, m, math.floor((self.alto - titulo:getSize().h) / 2))
end

local puesto

-- KOReader enseña su aviso y abre el libro; aquí solo se cambia lo que enseña.
return function(settings)
    if puesto then return end
    puesto = true
    local ReaderUI = require("apps/reader/readerui")
    local original = ReaderUI.showReaderCoroutine
    ReaderUI.showReaderCoroutine = function(reader, file, provider, seamless)
        Portadas.soltar() -- que abrir el libro no compita con las portadas
        if seamless or not settings:nilOrTrue("portada_al_abrir") then
            return original(reader, file, provider, seamless)
        end
        local bien, portada = pcall(Apertura.new, Apertura, { file = file })
        if not bien then
            require("logger").warn("KOzy: no se ha podido enseñar la portada:", portada)
            return original(reader, file, provider, seamless)
        end
        local show = UIManager.show
        UIManager.show = function(...)
            UIManager.show = show
            show(UIManager, portada, "ui")
            -- Como el aviso: fuera antes de seguir, y la pantalla no se repasa hasta que esté el libro.
            UIManager:scheduleIn(0, function() UIManager:close(portada, "ui") end)
        end
        original(reader, file, provider, seamless)
        UIManager.show = show
    end
end
