# Probar un cambio

## En cualquier equipo con Go y Python 3

Desde la raíz del proyecto ejecuta los siguientes comandos. Las pruebas del adaptador usan un panel simulado.

```bash
(cd Servidor && go vet ./... && go test ./...)
(cd Servidor/deploy && python3 -B -m unittest test_panel_v1)
python3 -B Pruebas/validar-arte.py
```

Para detectar carreras en las plataformas compatibles, ejecuta `go test -race ./...` en la carpeta del servidor.

## En un Mac con Xcode y Go

```bash
python3 -B Pruebas/flujo.py local
xcodebuild -quiet -project Marco.xcodeproj -scheme Marco \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build-for-testing
```

El primer comando ejecuta las regresiones, valida los gráficos y comprueba el contrato de Swift contra un servicio Go temporal. El segundo compila la app y las pruebas de interfaz sin instalar nada. Los resultados locales se escriben en una carpeta ignorada por Git.

## Con un equipo de ensayo

El modo `pi` necesita una Pi ARM64 y el alias SSH `marco-lab`. El modo `completo` añade un iPhone por USB con el modo de desarrollo habilitado y la firma de Xcode configurada. Exporta `DEVELOPMENT_TEAM` y `MARCO_BUNDLE` con tus valores locales. Usa una red de pruebas aislada. El servicio temporal en HTTP usa una identidad de prueba conocida y datos sintéticos. No publiques el puerto 18089.

El ejemplo de laboratorio usa `192.168.50.20`. Si lo adaptas, revisa las coincidencias en los dos clientes, el ejecutor SSH, la lista permitida del servidor de ensayo y el plist de pruebas. Después ejecuta lo siguiente.

```bash
python3 -B Pruebas/flujo.py completo
python3 -B Pruebas/flujo.py estado
```

La aprobación completa exige las dos trazas de ocho cambios, el mismo código y los casos de interfaz con y sin red. Probar la trama digital no comprueba el contraste, la alimentación ni la sujeción del conector.

## Contribuir

Reproduce cada error, añade una prueba que lo detecte y corrígelo en un cambio reversible. Separa las ramas por objetivo. Usa Conventional Commits en inglés e imperativo y explica el motivo de los cambios importantes. Escribe el PR en español con el alcance, las pruebas y la forma de revertirlo. Evita adjuntar archivos de un dispositivo real.
