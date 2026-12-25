# KOReader

Plugins de Yuski Labs para [KOReader](https://koreader.rocks).

## Metadatos y Portadas

Busca los datos, la sinopsis y la portada de tus libros en varias fuentes a la vez y los aplica en KOReader. Pensado para libros en español y pantallas de tinta electrónica.

| Ficha | Portadas | Aplicar |
|:---:|:---:|:---:|
| ![Ficha del libro](imagenes/ficha.png) | ![Cuadrícula de portadas](imagenes/portadas.png) | ![Qué aplicar](imagenes/aplicar.png) |

### Qué hace

- Consulta Google Books, Apple Books y Hardcover a la vez y monta la mejor ficha: título limpio, saga y número, sinopsis en español, etiquetas, ISBN y valoración.
- Si algo no te convence, cambias solo esa parte por la de otra fuente o la corriges a mano.
- Enseña las portadas en cuadrícula, con su tamaño real, y las amplía a pantalla completa.
- Traduce al español la sinopsis, la saga y las etiquetas que lleguen en otro idioma, con el traductor de Google y sin clave.
- Con Gemini (opcional) busca el nombre con el que se publicó la saga en España y mejora la traducción.
- Recuerda las sagas que corriges, para los demás libros de la serie.
- Revisa una carpeta entera, libro a libro.
- Renombra el archivo como `Autor [Saga 01] - Título`, solo si tú quieres.

No modifica el contenido del libro: guarda los datos y la portada como metadatos personalizados de KOReader. La única excepción es una saga equivocada escrita dentro de un epub, que KOReader no deja ocultar: el plugin pregunta antes de quitarla y guarda el original en `koreader/metaportadas_originales`.

### Instalación

1. Descarga este repositorio (**Code › Download ZIP**) y descomprímelo.
2. Copia la carpeta `metadatayportadas.koplugin` en la carpeta `plugins` de KOReader. En un Kindle es `koreader/plugins/`.
3. Reinicia KOReader.

Después se actualiza solo: menú de búsqueda (lupa) › **Metadatos y Portadas** › **Buscar actualizaciones**.

### Uso

Mantén pulsado un libro y toca **Metadatos y portada**. También puedes mantener pulsada una carpeta o seleccionar varios libros y usar el menú. Hay tres modos:

- **Automático**: monta la ficha y la enseña.
- **Paso a paso**: eliges los datos, luego la sinopsis y luego la portada.
- **Portada**: solo cambia la portada.

### Claves

Apple Books funciona sin nada. Google Books rechaza casi todas las búsquedas sin clave, así que conviene ponerla. Las demás fuentes también usan una clave tuya, que se guarda solo en tu dispositivo:

| Servicio | Para qué | Dónde se consigue |
|---|---|---|
| Hardcover | Sagas, número de volumen y valoración | hardcover.app/account/api |
| Gemini | Nombre español de la saga y traducciones | aistudio.google.com/apikey |
| Brave Search | Más portadas | api-dashboard.search.brave.com |
| Google Books | Que Google acepte las búsquedas | console.cloud.google.com |

Para buscar, el título y el autor (o el nombre del archivo) se envían a los servicios que tengas activos. Los textos en otro idioma se envían al traductor de Google. Las claves se guardan sin cifrar en los ajustes de KOReader, y KOReader no comprueba los certificados de las webs a las que se conecta: evita escribirlas o actualizar desde un wifi público.

Se escriben en **Metadatos y Portadas › Claves de los servicios**.

En **Probar y ordenar los modelos de Gemini** ves cuánto tarda cada modelo con tu clave y eliges cuáles usar y en qué orden. Si tu clave tiene la facturación activada, Google cobra cada petición.

### Requisitos

KOReader 2025.08 o posterior.
