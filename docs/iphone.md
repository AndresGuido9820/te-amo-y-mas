# Instalar en el iPhone

1. Prepara el [servidor en simulación con HTTPS](montaje.md#2-preparar-https). Necesitas macOS, Xcode y un iPhone con iOS 17 o posterior.
2. Crea un archivo llamado `Local.xcconfig` junto a [Marco.xcconfig](../Marco.xcconfig). Está excluido de Git. Sustituye las indicaciones por tus valores locales.

```xcconfig
MARCO_BUNDLE = org.example.mi-marco
DEVELOPMENT_TEAM = EQUIPO_DE_APPLE
MARCO_CERT_SHA256 = HUELLA_PUBLICA_EN_HEXADECIMAL
```

3. Abre `Marco.xcodeproj`, elige el esquema **Marco**, selecciona el iPhone y ejecuta la app. Acepta el permiso de red local. La primera ejecución crea la identidad del dispositivo en el llavero. La huella del certificado debe coincidir exactamente para abrir la sesión HTTPS.
4. En el Mac configura el alias SSH `marco-lab` con la cuenta y clave de la Pi. Verifica la identidad del servidor por un canal de confianza. El script requiere esa identidad registrada en SSH, el álbum en pausa, la carpeta privada en `~/marco-app/datos` y autorización para reiniciar la unidad `marco-app` sin interacción.
5. Desde la raíz, con el iPhone conectado y desbloqueado, ejecuta el alta inicial. Sustituye los dos ejemplos según tu instalación.

```bash
MARCO_DEVICE='nombre del iPhone' MARCO_BUNDLE='org.example.mi-marco' \
  python3 -B Servidor/deploy/registrar-principal.py
```

El script copia temporalmente la huella pública del iPhone y la registra mediante SSH. Rechaza reemplazar a un titular distinto. Vuelve a abrir la app y pulsa **Buscar mi marco**.

## Segundo teléfono

Instala la app en el otro teléfono con la misma huella del servidor. En el primero, toca el título y elige **Invitar otro iPhone**. Escribe la invitación en el segundo. Verifica que una modificación del tema se refleje en ambos. Si el teléfono está desconectado, espera a que recupere la sesión antes de repetir un cambio.

La firma de Apple y la identidad del marco son independientes. Conserva tu configuración de firma y el identificador de la app al renovarla. No compartas el archivo local, un código activo ni los archivos del llavero.
