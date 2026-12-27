"""Observa cambios en el código mientras permanece abierta la terminal."""
import time
from flujo import flujo,huella
ultima=None
try:
    while True:
        actual=huella()
        if actual!=ultima:
            time.sleep(1)
            if huella()!=actual:continue
            ultima=actual
            flujo('completo')
            print('Esperando cambios. Control + C para terminar.',flush=True)
        time.sleep(2)
except KeyboardInterrupt:
    print('Pruebas detenidas.')
