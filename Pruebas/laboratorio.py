"""Ejecuta un servidor de pruebas efímero en la Pi sin acceder al álbum del usuario."""
import contextlib, pathlib, subprocess, threading, time, re, urllib.request, urllib.error
home=pathlib.Path.home()
ssh=['ssh','-o','BatchMode=yes','-o','ConnectTimeout=8','-o','ForwardAgent=no','-o','StrictHostKeyChecking=yes','marco-lab']
@contextlib.contextmanager
def laboratorio(binario):
    folder=subprocess.check_output(ssh+['mktemp -d /tmp/marco-lab.XXXXXXXXXX'],text=True).strip()
    assert re.fullmatch(r'/tmp/marco-lab\.[a-zA-Z0-9]{10}',folder)
    proceso=None
    eventos=[]
    try:
        with open(binario,'rb') as source:
            subprocess.run(ssh+[f'umask 077; cat >{folder}/prueba && chmod 700 {folder}/prueba'],stdin=source,check=True)
        proceso=subprocess.Popen(ssh+[f'cd {folder} && MARCO_LAB=192.168.50.20:18089 TMPDIR={folder} exec ./prueba -test.run=^TestInterfaz$ -test.v'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
        def recoger():
            for line in proceso.stdout:
                if line.startswith('LAB '):
                    eventos.append(line.strip())
                    print(line.strip(),flush=True)
        lector=threading.Thread(target=recoger,daemon=True)
        lector.start()
        for _ in range(80):
            if proceso.poll()!=None:raise RuntimeError('El servidor temporal se detuvo')
            if eventos:
                try: urllib.request.urlopen('http://192.168.50.20:18089/api/state',timeout=1)
                except urllib.error.HTTPError as e:
                    if e.code==401:break
                except OSError:pass
            time.sleep(.15)
        else:raise RuntimeError('No responde la Pi de pruebas')
        yield eventos
    finally:
        if proceso:
            proceso.stdin.close()
            try:proceso.wait(timeout=10)
            except subprocess.TimeoutExpired:proceso.terminate()
            lector.join(2)
        subprocess.run(ssh+[f'rm -f {folder}/prueba; rmdir {folder}'],check=True)

def verificar(eventos):
    orden=['id=mar fav=false play=false','id=mar fav=true play=false ink=true','id=mar fav=true play=true ink=true','id=mar fav=true play=false ink=true','count=3 shuffle=true','count=4 shuffle=true','count=4 shuffle=true','id=jardin fav=true play=false ink=true count=4 shuffle=true']
    lineas=[e for e in eventos if e.startswith('LAB rev=')]
    if len(lineas)!=len(orden):raise AssertionError('Número de cambios distinto al esperado')
    for i,(evento,patron) in enumerate(zip(lineas,orden)):
        if patron not in evento or f'rev={4+i} ' not in evento: raise AssertionError('Diferencia al comprobar '+patron)
    if not re.search(r'id=[0-9a-f]{32} ',lineas[6]): raise AssertionError('La foto guardada no está seleccionada')
