<div align="center">

<img src="Marco/Assets.xcassets/Latido.imageset/Latido.svg" alt="" width="54">

# Te amo y más

**Un marco de tinta electrónica que hice para mi novia.**

iPhone · Raspberry Pi · 7,5 pulgadas · tres tintas

[Probar en el navegador](#probar-en-el-navegador) · [Montar el marco](docs/montaje.md) · [Abrir en Xcode](docs/iphone.md) · [Privacidad](SECURITY.md)

</div>

Quería regalarle una foto que pudiéramos cambiar entre los dos. Una tarde, una puerta de colores. Otro día, el mar. La elegimos desde el celular y se queda en la mesa, incluso cuando desconectamos la corriente.

| El paisaje de ejemplo | La misma imagen en tinta electrónica |
|:---:|:---:|
| ![Fachada amarilla con puerta verde y flores](Servidor/web/assets/jardin.jpg) | ![Vista previa en blanco, negro y rojo](docs/tinta.png) |

La imagen de la derecha sale del conversor del proyecto con el ajuste **Intenso**. Muestra los píxeles que se envían a la pantalla. El contraste del panel físico depende también del montaje.

## Probar en el navegador

Con Git y Go 1.24 o posterior, puedes recorrer el álbum y probar el carrusel sin conectar una pantalla. En macOS o Linux ejecuta lo siguiente.

```bash
git clone https://github.com/AndresGuido9820/te-amo-y-mas.git
cd te-amo-y-mas/Servidor
go run . -demo -addr 127.0.0.1:8080 -data "$(mktemp -d)"
```

Abre [el álbum local](http://127.0.0.1:8080), elige **Jardín** y toca **Ver tinta**. Prueba el modo aleatorio o el descanso nocturno. Detén el servidor con Ctrl + C. Cada arranque del ejemplo usa una carpeta temporal distinta. El modo de demostración solo admite conexiones locales y mantiene desactivado el controlador físico.

## Lo que hacemos con el marco

- **Elegir una foto.** En el iPhone se puede recortar, girar y ajustar el tono de un lote antes de enviarlo.
- **Dejar correr el álbum.** La Pi conserva el orden, las favoritas y el horario aunque cerremos la app.
- **Volver a un lugar.** El mapa y el plano sin internet agrupan las fotos por sitio. Abrir una foto en el mapa deja intacta la pantalla.
- **Compartir el regalo.** Dos teléfonos pueden compartir el marco, la portada, una frase y un sello. Cada teléfono conserva su propia identidad.

## Cómo llega la foto a la mesa

```mermaid
flowchart LR
    A["iPhone · SwiftUI"] -->|HTTPS local| B["Raspberry Pi · Go"]
    B <--> C[("Álbum y horario")]
    B --> D["640 × 384 · tres tintas"]
    D --> E["Vista previa"]
    D -->|SPI opcional| F["e-Paper B V1"]
```

La app funciona por la red de casa o por el punto de acceso del marco. El Mac sirve para compilar, instalar y probar. El servidor procesa las fotos localmente. El mapa de Apple puede usar internet para cargar cartografía. Para prescindir de ella, elige el plano local.

| Si te interesa… | Empieza aquí |
|---|---|
| El conversor y la paleta | [Motor de imagen en Go](Servidor/imagen/tone.go) |
| La lista de componentes, la Pi y el HAT | [Montaje por etapas](docs/montaje.md) |
| Firma, certificado y vinculación | [Configuración del iPhone](docs/iphone.md) |
| El catálogo y el modo sin conexión | [Datos de los álbumes](docs/albumes.md) |
| Repetir las pruebas o proponer cambios | [Pruebas y contribuciones](docs/pruebas.md) |

## Estado del proyecto

La versión pública incluye tres paisajes de demostración y postales de ejemplo. Las fotos del regalo, los mensajes, las coordenadas personales, las identidades de los teléfonos y las claves quedan fuera del repositorio.

El servidor se puede ejecutar en simulación. La configuración física está pensada para el **Waveshare 7.5inch e-Paper (B) V1 de 640 × 384** con HAT antiguo. El arranque de la red directa, la sincronización con dos iPhone reales y el contraste de cada montaje se deben comprobar en el equipo final.
