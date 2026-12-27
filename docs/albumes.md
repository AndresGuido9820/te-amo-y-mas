# Dos colecciones para usos distintos

**El álbum del marco** contiene la lista de reproducción. El servicio Go mantiene el orden, las favoritas, la foto seleccionada, la revisión y la programación en `datos/album.json`. Cuando recibe una imagen, prepara la foto, la miniatura y los archivos de tinta para mostrarla sin repetir el cálculo en cada refresco.

**Lugares** es una colección de consulta. El servidor la lee desde `datos/lugares/` y la sirve por HTTPS a los teléfonos vinculados. Empieza vacía. Para pasar una imagen al carrusel, abre el visor y toca **Añadir al álbum del marco**.

## Preparar una colección privada

Prepara los JPEG sin coordenadas EXIF ni metadatos personales. Crea una miniatura por foto. El identificador de una foto corresponde a los primeros 32 caracteres hexadecimales en minúsculas del SHA-256 de los bytes finales de la imagen grande.

```text
datos/lugares/
├── indice.json
├── foto/<id>.jpg
└── mini/<id>.jpg
```

Ejemplo ficticio para el índice. Sustituye el identificador por el que calculaste con tu imagen. Puedes omitir las dos coordenadas si prefieres que el sitio solo aparezca en la lista.

```json
{
  "sitios": [{
    "id": "isla",
    "nombre": "La isla",
    "lat": 0.01,
    "lon": 0.02,
    "fotos": [{
      "id": "abcdefabcdefabcdefabcdefabcdefab",
      "fecha": "2001-01-01"
    }]
  }]
}
```

Cada sitio necesita un nombre y al menos una foto. Evita identificadores repetidos dentro de un mismo sitio. El sitio opcional `isla` activa una pestaña propia en el mapa. Publica primero los JPEG en el almacenamiento privado del marco y reemplaza el índice al final mediante un cambio de nombre atómico en el mismo sistema de archivos.

## Cuando se corta la conexión

La app compara la versión del índice, recupera los archivos faltantes en grupos de hasta cuatro y activa la nueva colección al completar la descarga. Usa **Plano sin internet** para consultar la copia del iPhone. Si falta una imagen, vuelve a conectarte y toca **Volver a descargar**.

La portada, la frase, el color y el sello usan el servicio separado de personalización. Si dos teléfonos cambian un valor antes de sincronizarse, la app permite elegir qué copia compartir.
