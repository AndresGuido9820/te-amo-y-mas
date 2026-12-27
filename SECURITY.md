# Privacidad y seguridad

- La aplicación de iPhone comprueba la huella del certificado TLS y conserva la identidad en el llavero. El servidor admite dos teléfonos. Las invitaciones son de un solo uso.
- Mantén la instalación en una red de confianza. La interfaz web de simulación usa HTTP y omite la vinculación en el modo local de demostración. No publiques los puertos del marco en internet.
- Conserva el directorio de datos, las claves, el certificado y la configuración de firma fuera de Git. Protege el acceso a la microSD y a las copias de seguridad. El control de acceso de la API no cifra el contenido de la tarjeta.
- Antes de publicar cambios, revisa `git diff --cached` y la lista completa de archivos. Inspecciona las imágenes manualmente y ejecuta `gitleaks git --redact` en el historial. La lista de exclusión de Git no protege archivos que ya estaban versionados.
- Una foto que ya se descargó puede seguir en un dispositivo desconectado. Revocar el acceso impide nuevas consultas al servicio. Si necesitas retirar una copia existente, revisa también los teléfonos y sus respaldos.

Si detectas una exposición, revoca o rota el material afectado y avisa al responsable por un canal privado. Evita publicar claves, identificadores, capturas personales o registros completos en incidencias.
