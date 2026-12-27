"""Una pasada por cada cambio. El recorrido completo exige dispositivo, XCUITest y Pi."""
import os,sys,subprocess as sp,shutil,tempfile,time,datetime,pathlib,json,hashlib
from laboratorio import laboratorio,verificar
P=pathlib.Path(__file__).resolve().parent.parent
os.chdir(P)
go=shutil.which('go') or 'go'
salida=P/'Resultados'
salida.mkdir(exist_ok=True)
def huella():
    h=hashlib.sha256()
    for f in sorted(P.rglob('*')):
        if f.is_file() and (f.name=='marco-ap' or f.suffix in ('.xcconfig','.service','.conf','.swift','.go','.py','.xcscheme','.pbxproj','.plist','.jpg','.png','.command','.mod','.json','.js','.html','.css','.svg')) and 'Resultados' not in f.parts and 'xcuserdata' not in f.parts and '.git' not in f.parts:
            h.update(str(f.relative_to(P)).encode())
            h.update(f.read_bytes())
    return h.hexdigest()
def publicar(info):
    temporal=salida/'actual.tmp'
    temporal.write_text(json.dumps(info,ensure_ascii=False,indent=2)+'\n')
    temporal.replace(salida/'actual.json')
def ejecutar(*cmd,**opts):
    sp.run(cmd,check=True,**opts)
def valido(datos):
    if datos.get('huella')!=huella() or any(datos.get(k)!='OK' for k in ['Go','Swift','Pi','Interfaz iPhone']):return False
    try:
        for key in ['acciones Swift','acciones iPhone']: verificar(datos.get(key,[]))
    except (AssertionError,TypeError,AttributeError):return False
    informe=salida/(datos.get('fecha','')+'.xcresult')
    if not informe.is_dir():return False
    try:
        arbol=json.loads(sp.check_output(['xcrun','xcresulttool','get','test-results','tests','--path',str(informe)],stderr=sp.DEVNULL))
        def casos(n):
            if isinstance(n,list):
                for item in n: yield from casos(item)
            elif isinstance(n,dict):
                if n.get('nodeType')=='Test Case': yield n
                for v in n.values(): yield from casos(v)
        pruebas=list(casos(arbol))
        return all(c.get('result')=='Passed' for c in pruebas) and {'testControlDelMarco()','testSinRed()'} <= {c.get('name') for c in pruebas}
    except (OSError,ValueError,sp.CalledProcessError):return False

def flujo(modo):
    marca=datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    datos={'fecha':marca,'huella':huella(),'Go':'pendiente','Swift':'pendiente','Pi':'pendiente','Interfaz iPhone':'pendiente'}
    publicar(datos)
    paso='Go'
    try:
        with tempfile.TemporaryDirectory() as carpeta:
            tmp=pathlib.Path(carpeta)
            ejecutar(sys.executable,'-B','Pruebas/regresion.py')
            ejecutar(sys.executable,'-B','Pruebas/validar-arte.py')
            ejecutar(go,'test','./...',cwd='Servidor')
            ejecutar(go,'build','-o',tmp/'servicio','.',cwd='Servidor')
            datos[paso]='OK'
            paso='Swift'
            ejecutar(sys.executable,'-B','Pruebas/validar.py',tmp/'servicio')
            datos[paso]='OK'
            if modo!='local':
                paso='Pi'
                ejecutar(go,'test','-c','-tags','interfaz','-ldflags=-s -w','-o',tmp/'ensayo','.',cwd='Servidor',env=dict(os.environ,GOOS='linux',GOARCH='arm64',CGO_ENABLED='0'))
                ejecutar('swiftc','-swift-version','5','Marco/Servicio.swift','Pruebas/FlujoPi.swift','-o',tmp/'flujo')
                with laboratorio(tmp/'ensayo') as eventos:
                    ejecutar(tmp/'flujo',timeout=90)
                    verificar(eventos)
                datos['acciones Swift']=eventos[1:]
                datos[paso]='OK'
            if modo=='completo':
                paso='Interfaz iPhone'
                publicar(datos)
                from dispositivo import iphone
                udid,equipo,_=iphone()
                args=['xcodebuild','-quiet','-project','Marco.xcodeproj','-scheme','Marco','-destination','platform=iOS,id='+udid,'-configuration','Debug','-parallel-testing-enabled','NO','-derivedDataPath',str(pathlib.Path.home()/'Library/Developer/Xcode/DerivedData/MarcoDemo'), 'DEVELOPMENT_TEAM='+equipo]
                ejecutar(*args,'-allowProvisioningUpdates','-allowProvisioningDeviceRegistration','build-for-testing')
                with laboratorio(tmp/'ensayo') as eventos:
                    ejecutar(*args,'-resultBundlePath',salida/(marca+'.xcresult'),'test-without-building',timeout=342)
                    verificar(eventos)
                datos['acciones iPhone']=eventos[1:]
                datos[paso]='OK'
            if datos['huella']!=huella():raise RuntimeError('Cambió el código durante las pruebas. Repetir.')
    except Exception as e:
        if isinstance(e,RuntimeError): datos['motivo']=str(e)
        datos[paso]='bloqueada' if isinstance(e,RuntimeError) else 'falló'
        print('Se detuvo en',paso,str(e) if isinstance(e,RuntimeError) else type(e).__name__)
    finally:
        publicar(datos)
        (salida/(marca+'.json')).write_text(json.dumps(datos,ensure_ascii=False,indent=2)+'\n')
    print({k:v for k,v in datos.items() if not isinstance(v,list)})
    if modo=='completo': print('E2E iPhone aprobado' if valido(datos) else 'E2E iPhone sin aprobar')
    return valido(datos) if modo=='completo' else datos['Pi' if modo=='pi' else 'Swift']=='OK'
if __name__=='__main__':
    modo=sys.argv[1] if len(sys.argv)>1 else 'completo'
    if modo=='estado':
        sys.exit(0 if valido(json.loads((salida/'actual.json').read_text())) else 1)
    if modo not in ('local','pi','completo'):sys.exit('Usa local, pi, completo o estado')
    sys.exit(0 if flujo(modo) else 1)
