"""Validación aislada. Pasar como argumento el ejecutable del servicio de Go para el Mac."""
from pathlib import Path
import socket, subprocess, sys, tempfile, time
base=Path(__file__).resolve().parent.parent
server=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(dir='/tmp') as d:
    ruta=Path(d)
    tool=ruta/'contrato'
    subprocess.run(['swiftc','-swift-version','5','Marco/Servicio.swift','Pruebas/Contrato.swift','-o',tool],cwd=base,check=True)
    with socket.socket() as s:
        s.bind(('127.0.0.1',0))
        host='127.0.0.1:'+str(s.getsockname()[1])
    app=subprocess.Popen([server,'-addr',host,'-data',ruta])
    try:
        for _ in range(200):
            if (ruta/'pair.sock').exists():break
            time.sleep(.05)
        with socket.socket(socket.AF_UNIX) as sock:
            sock.connect(str(ruta/'pair.sock'))
            subprocess.run([tool,'http://'+host],input=sock.recv(32),cwd=base,check=True)
    finally:
        app.terminate()
        app.wait()
