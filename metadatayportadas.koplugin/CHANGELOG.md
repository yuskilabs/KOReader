# Novedades

## 3.2.3
- Se quita un dato que KOReader ya no usa y que dejaba un aviso en el registro al arrancar. No cambia nada en el uso.

## 3.2.2
- Al quitar la saga de un epub ya no se guarda una copia del original. Antes de sustituirlo se comprueba que el libro nuevo es igual en todo lo demás.

## 3.2.1
- La saga del archivo se puede quitar también si KOReader guarda el progreso por el contenido del libro («hash»).
- Si no se puede quitar, dice por qué.

## 3.2.0
- Si el epub trae escrita una saga que el libro no tiene, el plugin se ofrece a quitarla del archivo. Guarda el original en koreader/metaportadas_originales.

## 3.1.2
- Las fuentes de los datos, la sinopsis y la portada van ahora junto a la portada, y la sinopsis gana ese espacio.

## 3.1.1
- Compara la portada de cada fuente y se queda con la de más calidad, sin pasar de lo que aprovecha la pantalla de un Kindle.
- Reconoce mejor el mismo libro en Apple Books cuando allí solo lleva el nombre de la saga.
- La ficha dice de dónde sale la portada y qué tamaño tiene.

## 3.1.0
- «Probar y ordenar los modelos de Gemini», en el menú: prueba todos los que admite tu clave con un libro de ejemplo y eliges cuáles usar y en qué orden.

## 3.0.3
- Arreglada la actualización desde el menú en KOReader 2026.07.

## 3.0.2
- Gemini usa primero su modelo más rápido (Flash-Lite), y Flash si ese falla.
- La ficha enseña el año original de la obra cuando se conoce.
- «Probar Gemini», en el menú: dice cuánto tarda cada modelo o qué error da.

## 3.0.1
- La sinopsis, la saga y las etiquetas salen en español aunque Gemini falle o no tenga clave: de reserva las traduce el traductor de Google.
- Junta mejor las fuentes cuando una pone la saga en el título y otra no.
- La búsqueda se limpia sola cuando el título del archivo trae guiones bajos o el autor repetido.
- La lista de resultados enseña solo los libros que encajan; los demás quedan detrás de «Ver también otros libros».
- El año ya no es el de la obra original cuando la edición es española.
- Si Gemini falla, la ficha dice por qué.
- La revisión con Gemini es más rápida: le pide razonar menos y no insiste si está saturado.
- La espera de Gemini pasa de 90 a 35 segundos como máximo, y el aviso lo indica.

## 3.0.0
- Plugin reescrito, con pantallas nuevas.
- Busca en todas las fuentes a la vez, sin bloquear la pantalla, y se puede cancelar.
- Una sola ficha en la que se cambian los datos, la sinopsis o la portada por los de otra fuente.
- Recuerda los nombres de saga que corriges.
- Al aplicar, eliges qué guardar y ves el nombre nuevo del archivo.
- Se actualiza desde el propio menú.
