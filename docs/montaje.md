# De la mesa de pruebas al marco

## Materiales

| Pieza | Cómo comprobarla |
|---|---|
| Raspberry Pi 3 Model B+ | [Ficha de la placa](https://www.raspberrypi.com/products/raspberry-pi-3-model-b-plus/). La entrada de alimentación es micro-USB de 5 V y requiere una fuente de calidad de 2,5 A o más. |
| MicroSD con Raspberry Pi OS de 64 bits | Comprueba la arquitectura con `uname -m`. El ejemplo de compilación cruzada requiere `aarch64`. |
| Waveshare 7.5inch e-Paper (B) V1 | Resolución de 640 × 384 y pigmentos negro, blanco y rojo. [Ficha técnica de la versión B](https://files.waveshare.com/upload/2/29/7.5inch_e-paper-b-Specification.pdf). |
| HAT SPI antiguo sin PWR, adaptador y cinta | Comprueba la orientación del contacto y la referencia del conector con la placa sin alimentación. El controlador espera RST 17, DC 25, BUSY 24 y CS 8 en numeración BCM. |
| Cable Ethernet y monitor HDMI | Útiles para configurar la placa antes de habilitar la red directa. |

## 1. Arrancar en simulación

Primero ejecuta la [demostración](../README.md#probar-en-el-navegador). Para compilar el servidor desde un equipo con Go, entra en la carpeta del repositorio.

```bash
cd Servidor
go test ./...
GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -o /tmp/marco .
```

La [unidad de ejemplo](../Servidor/deploy/marco-app.service) usa una cuenta sin privilegios llamada `marco`. Sitúa el ejecutable en `/home/marco/marco-app/marco` y crea la carpeta `datos` en ese mismo directorio con permisos 700 para la cuenta del servicio. Mantén esa carpeta fuera del repositorio. Antes de instalar la unidad en systemd, adapta la cuenta, la ruta y la subred permitida. Restringe el puerto HTTP 8080 a la interfaz local con el cortafuegos de la Pi. Reserva HTTPS 8443 para los teléfonos de tu red de confianza.

## 2. Preparar HTTPS

El proceso usa `datos/wifi/pi.crt` y `datos/wifi/pi.key`. En una instalación nueva, ejecuta como usuario del servicio desde su directorio privado. El ejemplo se detiene si ya hay material TLS. Ajusta el nombre y las direcciones de ejemplo en el certificado y en [Servicio.swift](../Marco/Servicio.swift) antes del alta.

```bash
(
  set -eu
  umask 077
  mkdir -p datos/wifi
  cd datos/wifi
  test ! -e pi.crt && test ! -e pi.key || exit 1
  openssl req -x509 -newkey rsa:3072 -nodes -days 365 -subj /CN=marco.local \
    -addext 'subjectAltName=DNS:marco.local,IP:192.168.50.20,IP:10.42.0.1' \
    -keyout pi.key -out pi.crt
  openssl x509 -in pi.crt -outform DER | sha256sum
)
```

En el servicio añade `Environment=MARCO_TLS=1` bajo `[Service]`. Instala la unidad, recarga systemd y arranca en simulación. Confirma con `systemctl is-active marco-app`. Usa la huella pública de 64 dígitos hexadecimales desde la consola de confianza para [vincular el iPhone](iphone.md). Guarda la clave privada únicamente en la Pi y planifica la renovación del certificado y de su huella.

## 3. Red directa opcional

El equipo necesita soporte simultáneo de estación y punto de acceso en el mismo canal. El script usa Bash, iw, nftables, hostapd y dnsmasq. Prepara acceso local o por Ethernet antes de cambiar la red.

- El script [marco-ap](../Servidor/deploy/marco-ap) se instala en `/usr/local/sbin/`. Define `MARCO_COUNTRY` en la unidad con el código regulatorio del país de uso.
- [80-marco-ap.conf](../Servidor/deploy/80-marco-ap.conf) va en `/etc/NetworkManager/conf.d/` y deja la interfaz virtual bajo control del script.
- [marco-ap.service](../Servidor/deploy/marco-ap.service) y el complemento [40-wifi.conf](../Servidor/deploy/40-wifi.conf) de `marco-app.service.d` consumen la misma credencial cifrada de systemd, llamada `marco-ap`. Prepara una contraseña aleatoria única de entre 16 y 63 caracteres ASCII mediante el gestor local de credenciales de systemd. El valor descifrado contiene solo la contraseña, sin salto final. No la pongas en archivos del proyecto.
- La red de ejemplo se llama **Marco-Local** y usa `10.42.0.0/24`. Comprueba que no coincida con tu red de casa. La red directa ofrece DHCP y acceso al marco por HTTPS. El iPhone puede indicar que no hay internet.

## 4. Activar la pantalla al final

Mantén la simulación mientras falten pruebas de alimentación, cierre del flex o identificación de la placa. Este adaptador requiere SPI habilitado, permisos del usuario para GPIO y SPI, Python 3 con `lgpio` y `spidev`, y el [controlador original de Waveshare](https://github.com/waveshareteam/e-Paper/blob/master/RaspberryPi_JetsonNano/python/lib/waveshare_epd/epd7in5bc.py) instalado en la ruta esperada por [panel_v1.py](../Servidor/deploy/panel_v1.py). Revisa la compatibilidad del controlador antes de instalarlo.

Con el álbum en pausa, instala el adaptador ejecutable junto al servidor y revisa [30-panel-v1.conf](../Servidor/deploy/30-panel-v1.conf) antes de añadirlo a los complementos de la unidad. Empieza con una sola foto. El servicio separa los refrescos físicos por al menos 180 segundos y acota la espera de BUSY. Una señal de finalización no demuestra que los pigmentos hayan alcanzado el contraste esperado. Para volver a simulación, retira el complemento físico, recarga systemd y reinicia el servicio.
