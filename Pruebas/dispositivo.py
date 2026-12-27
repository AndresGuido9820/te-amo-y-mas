"""Selecciona exclusivamente el iPhone cableado y el equipo elegido en Xcode."""
import json,subprocess as sp,pathlib,os
def modo_desarrollador(x):
    modo=x.get('deviceProperties',{}).get('developerModeStatus')
    if modo is None:
        result=sp.run(['xcrun','devicectl','device','info','details','--device',x['identifier'],'--timeout','12','--quiet','--json-output','-'],capture_output=True,text=True)
        try:modo=json.loads(result.stdout)['result']['deviceProperties']['developerModeStatus']
        except (KeyError,ValueError,TypeError):raise RuntimeError('Desbloquea el iPhone y verifica la conexión USB en Xcode.')
    if modo=='disabled':raise RuntimeError('Activa el modo de desarrollador en el iPhone y confirma después de reiniciar.')
    if modo!='enabled':raise RuntimeError('No se pudo confirmar el modo de desarrollador del iPhone.')
def iphone():
    if sp.run(['xcodebuild','-checkFirstLaunchStatus'],stdout=sp.DEVNULL,stderr=sp.DEVNULL).returncode:
        raise RuntimeError('Completa la licencia y el primer inicio de Xcode.')
    project=pathlib.Path(__file__).resolve().parent.parent/'Marco.xcodeproj/project.pbxproj'
    data=json.loads(sp.check_output(['plutil','-convert','json','-o','-',project]))
    settings=[v.get('buildSettings',{}) for v in data['objects'].values()]
    equipos={s.get('DEVELOPMENT_TEAM') for s in settings if s.get('DEVELOPMENT_TEAM') and not s.get('TEST_TARGET_NAME')}
    if os.getenv('DEVELOPMENT_TEAM'): equipos={os.environ['DEVELOPMENT_TEAM']}
    result=sp.run(['xcrun','devicectl','list','devices','--quiet','--json-output','-'],capture_output=True,text=True)
    try:devices=json.loads(result.stdout)['result']['devices']
    except Exception:raise RuntimeError('Revisa la lista del Device Hub de Xcode.')
    telefonos=[x for x in devices if x['hardwareProperties'].get('deviceType')=='iPhone' and x['connectionProperties'].get('transportType')=='wired']
    if len(telefonos)!=1:raise RuntimeError('Conecta por USB un solo iPhone y desbloquéalo.')
    x=telefonos[0]
    if x['connectionProperties'].get('pairingState')!='paired':raise RuntimeError('Confirma la confianza del iPhone en este Mac.')
    pendientes=[]
    if len(equipos)!=1:pendientes.append('Selecciona Personal Team en Marco → Signing & Capabilities de Xcode.')
    try:modo_desarrollador(x)
    except RuntimeError as e:pendientes.append(str(e))
    if pendientes:raise RuntimeError(' '.join(pendientes))
    return x['hardwareProperties']['udid'],equipos.pop(),x['identifier']

def abrir(dest):
    result=sp.run(['xcrun','devicectl','device','process','launch','--quiet','--device',dest,os.environ['MARCO_BUNDLE']],capture_output=True,text=True)
    if result.returncode==0:return
    detalle=(result.stdout+result.stderr).lower()
    if 'not been explicitly trusted' in detalle:
        raise RuntimeError('Marco está instalada. iOS bloqueó la apertura. Revisa tu cuenta en Ajustes → General → VPN y gestión de dispositivos. Si Marco aparece con tu propia cuenta y quieres usarla, pulsa Confiar y abre la app.')
    if 'locked' in detalle:
        raise RuntimeError('Marco está instalada. Desbloquea el iPhone y abre la app.')
    raise RuntimeError('Marco está instalada, pero el iPhone no confirmó la apertura. Ábrela desde su ícono y revisa el aviso de iOS.')

def instalar():
    os.chdir(pathlib.Path(__file__).resolve().parent.parent)
    udid,team,dest=iphone()
    ruta=pathlib.Path.home()/'Library/Developer/Xcode/DerivedData/MarcoDemo'
    print('Compilando para el iPhone conectado…',flush=True)
    sp.run(['xcodebuild','-quiet','-project','Marco.xcodeproj','-scheme','Marco','-configuration','Debug','-destination','platform=iOS,id='+udid,'-derivedDataPath',ruta,'-allowProvisioningUpdates','-allowProvisioningDeviceRegistration','DEVELOPMENT_TEAM='+team,'build'],check=True)
    app=ruta/'Build/Products/Debug-iphoneos/Marco.app'
    sp.run(['xcrun','devicectl','device','install','app','--quiet','--device',dest,app],check=True)
    abrir(dest)
    print('Instalación completa. Abre Marco en el Wi-Fi de casa o en Marco-Local. El segundo iPhone usa la invitación del primero.')
if __name__=='__main__':
    try: instalar()
    except RuntimeError as e:raise SystemExit(str(e))
    except sp.CalledProcessError:raise SystemExit('No terminó la instalación. Revisa la firma y el estado del dispositivo en Xcode.')
