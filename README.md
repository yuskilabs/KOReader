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

No modifica el contenido del libro: guarda los datos y la portada como metadatos personalizados de KOReader. La única excepción es una saga equivocada escrita dentro de un epub, que KOReader no deja ocultar: el plugin pregunta antes de quitarla y no cambia nada más del archivo.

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

## KOzy

Una pantalla de inicio sencilla y ligera para KOReader: se dibuja al abrirla y se cierra al leer, sin nada trabajando de fondo. Pensada para un Kindle Voyage, en vertical.

| Inicio | Biblioteca | Menú | Lectura |
|:---:|:---:|:---:|:---:|
| ![Pantalla de inicio](imagenes/kozy-inicio.png) | ![Biblioteca](imagenes/kozy-biblioteca.png) | ![Menú](imagenes/kozy-menu.png) | ![Lectura](imagenes/kozy-lectura.png) |

### Qué hace

- Enseña el libro que lees, su sinopsis, lo que te queda y tus estadísticas de la semana. Toca la sinopsis para leerla entera.
- Para evitar toques accidentales, los libros de la cola y de la biblioteca se abren con dos toques: el primero enseña su información. El que estás leyendo se abre con uno.
- Al abrir un libro, su portada ocupa toda la pantalla en lugar del aviso de KOReader.
- Pone en cola los siguientes (cuatro o los que quieras, de 2 a 6): los que elijas y, en los huecos, el siguiente de la saga y lo último añadido.
- Abre una biblioteca con los libros y las carpetas, y el nombre debajo. Cada carpeta lleva dos sombras detrás y cuántos libros tiene; cada libro, su número en la saga. Los libros terminados llevan una marca y los empezados, una barra de avance.
- Calcula cuándo acabarás el libro y, al terminarlo, te propone el siguiente de la saga o de tu cola.
- Los iconos de abajo de la biblioteca sirven para ordenarla (nombre, saga o últimos añadidos), elegir qué ver (autores, sagas, a medias, todos, sin empezar o terminados) y poner varios libros en la cola a la vez.
- La biblioteca se abre donde la dejaste y, al tocar el número de página, salta a la letra que elijas. Con **KOzy › Preparar todas las portadas** se sacan todas de una vez.
- En la biblioteca, los botones físicos del Kindle pasan página.
- Al leer, enseña arriba la hora, el tiempo de la sesión, el capítulo y la batería, y abajo el avance del libro con sus capítulos y las páginas.
- Cierra cualquier ventana de KOReader deslizando hacia abajo desde la parte alta, o toca la X por ti si deslizas en diagonal. Se pueden quitar en el menú de KOzy.
- Al leer, la primera pestaña del menú de arriba enseña el libro y seis accesos rápidos, que también se pueden cambiar.
- La biblioteca tiene 4 columnas y 3 filas, y se pueden cambiar. Las etiquetas y el lomo de las portadas se pueden quitar.
- Deja elegir la red Wi-Fi, aunque el Kindle ya esté conectado a otra.
- Tiene una barra con la biblioteca y cinco atajos. Mantén pulsado uno para moverlo o cambiarle la acción, el icono o el nombre.
- Los iconos de Wi-Fi, luz, modo noche y batería muestran su estado.

### Instalación

1. Copia la carpeta `kozy.koplugin` en la carpeta `plugins` de KOReader.
2. Desactiva cualquier otro plugin de pantalla de inicio.
3. Reinicia KOReader.

Después se actualiza solo: **Herramientas › KOzy › Buscar actualizaciones**.

Los iconos son del [Solar Icon Set](https://www.figma.com/community/file/1166831539721848736) de 480 Design, con licencia CC BY 4.0.
