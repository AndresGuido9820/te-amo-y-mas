import unittest
from unittest.mock import patch
from dispositivo import modo_desarrollador, abrir
from flujo import huella,valido,P
from laboratorio import verificar
class Invariantes(unittest.TestCase):
    def setUp(self):
        # Datos sintéticos. La suite se ejecuta incluso en un clon sin informes previos.
        self.traza = []
        for i in range(8):
            photo = "mar" if i < 6 else ("a" * 32 if i == 6 else "jardin")
            flags = [i != 0, i == 2, i > 0, i >= 4]
            fav, play, ink, shuffle = [str(flag).lower() for flag in flags]
            self.traza.append(f"LAB rev={i+4} id={photo} fav={fav} play={play} ink={ink} count={3 if i<5 else 4} shuffle={shuffle}")
    @patch("dispositivo.sp.run")
    def test_modo_en_detalles_del_iphone(self,run):
        dispositivo={"identifier":"equipo-de-prueba","deviceProperties":{}}
        run.return_value.stdout='{"result":{"deviceProperties":{"developerModeStatus":"disabled"}}}'
        with self.assertRaisesRegex(RuntimeError,'Activa el modo'):modo_desarrollador(dispositivo)
        run.return_value.stdout='{"result":{"deviceProperties":{"developerModeStatus":"enabled"}}}'
        modo_desarrollador(dispositivo)
        run.return_value.stdout='{}'
        with self.assertRaises(RuntimeError):modo_desarrollador(dispositivo)
    @patch.dict('os.environ', MARCO_BUNDLE='org.example.marco')
    @patch("dispositivo.sp.run")
    def test_instalacion_y_apertura_son_distintas(self,run):
        run.return_value.stdout=''
        run.return_value.returncode=1
        run.return_value.stderr='profile has not been explicitly trusted by the user'
        with self.assertRaisesRegex(RuntimeError,'instalada.*Confiar'):abrir('prueba')
        run.return_value.stderr='device is locked'
        with self.assertRaisesRegex(RuntimeError,'instalada.*Desbloquea'):abrir('prueba')
        run.return_value.returncode=0
        abrir('prueba')
    def test_tema_solo_fotos_y_frase(self):
        s=(P/'Marco/Pareja.swift').read_text()
        campos=s.split('private struct Preferencias: Codable {',1)[1].split('}',1)[0]
        self.assertEqual([l.split()[1].strip(':') for l in campos.splitlines() if 'var ' in l],['frase','sello','color'])
        self.assertNotIn('.fileImporter', (P/'Marco/Nosotros.swift').read_text())
    def test_preferencias_por_telefono(self):
        # Sin abrir dispositivos ni utilizar el almacén de preferencias del usuario.
        import subprocess
        edicion=(P/'Marco/Edicion.swift').read_text()
        prefs=edicion[edicion.index('struct PreferenciasLocales {'):edicion.index('struct Editor: View')]
        servicio=(P/'Marco/Servicio.swift').read_text()
        ajustes=servicio[servicio.index('struct Ajustes {'):servicio.index('enum Variante:')]
        dobles="""
enum Marco { static let ensayo = false }
final class UserDefaults {
    static let standard = UserDefaults()
    var datos: [String:Any] = [:]
    func string(forKey k:String)->String? { datos[k] as? String }
    func bool(forKey k:String)->Bool { datos[k] as? Bool ?? false }
    func set(_ v:Any, forKey k:String) { datos[k] = v }
}
"""
        control="""
let uno = UserDefaults(), dos = UserDefaults()
let prefs = PreferenciasLocales(ensayo:false, almacen:uno)
var entrada = Ajustes()
entrada.tono="paper"; entrada.encuadre="contain"
entrada.nombre="Prueba"; entrada.giro=90; entrada.x=0.1; entrada.y=0.2
prefs.guardar(entrada); prefs.tinta=true; prefs.favoritas=true
let prueba = PreferenciasLocales(ensayo:true, almacen:uno)
precondition(!prueba.tinta && !prueba.favoritas && prueba.ajustes.tono==Ajustes().tono)
prueba.guardar(Ajustes()); prueba.tinta=false; prueba.favoritas=false
let deNuevo = PreferenciasLocales(ensayo:false, almacen:uno)
let valores = deNuevo.ajustes
precondition(deNuevo.tinta && deNuevo.favoritas && uno.datos.count==4)
precondition(valores.tono=="paper" && valores.encuadre=="contain")
precondition(valores.nombre.isEmpty && valores.giro==0 && valores.x==0.5 && valores.y==0.5)
let otro = PreferenciasLocales(ensayo:false, almacen:dos)
precondition(!otro.tinta && !otro.favoritas && otro.ajustes.encuadre==Ajustes().encuadre)
"""
        r=subprocess.run(['swift','-swift-version','5','-'],input=dobles+ajustes+prefs+control,
                         capture_output=True,text=True,timeout=60)
        self.assertEqual(r.returncode,0,r.stderr[:1200])
    def test_sincronizacion_selectiva(self):
        # Ejecuta la lógica de producción contra dos carpetas efímeras y un servicio en memoria.
        import subprocess,tempfile
        from pathlib import Path
        fuente=(P/'Marco/Pareja.swift').read_text().split('struct FirmaPareja: View',1)[0]
        ubicacion='FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?'
        self.assertIn(ubicacion,fuente)
        fuente=fuente.replace(ubicacion,'directorio?')
        doble=r"""
enum Problema: Error { case foto }
struct Momento {
    let claves: [String]
    static let todos=[Momento(claves:["cabana","cabana2","cabana3"])]
    let titulo="Prueba"
}
func imagen(_ datos: Data) -> Bool? { datos.isEmpty ? nil : true }
var directorio: URL?
@MainActor final class Servicio {
    var permitePareja=false, solicitudes=0
    var datos:[String:Data]=[:], versiones:[String:String]=[:]
    var alSubir:(()->Void)?
    func leerPareja() async throws -> [String:String] { solicitudes+=1; return versiones }
    func leerDato(_ clave:String) async throws -> Data { solicitudes+=1; return datos[clave]! }
    func subirDato(_ clave:String,_ valor:Data,anterior:String) async throws -> String {
        solicitudes+=1
        guard anterior == (versiones[clave] ?? "") else { throw Problema.foto }
        datos[clave]=valor
        versiones[clave]="v"+String(solicitudes)
        alSubir?()
        alSubir=nil
        return versiones[clave]!
    }
}
@MainActor func controles() async throws {
    func movil(_ nombre:String)->Pareja {
        directorio=URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(nombre)
        return Pareja(ensayo:false)
    }
    let api=Servicio(), a=movil("a")
    a.elegir("Prueba")
    await a.sincronizar(api)
    api.permitePareja=true
    await Pareja(ensayo:true).sincronizar(api)
    precondition(api.solicitudes==0)
    a.elegirColor("Bosque")
    a.elegirSello("Brote")
    try a.guardarFoto(Data([1]))
    try a.agregarMemoria(Data([2]))
    try a.agregarMemoria(Data([3]))
    try a.asignar(Data([4]), a:"cabana3")
    await a.sincronizar(api)
    let b=movil("b")
    await b.sincronizar(api)
    precondition(a.fotos==b.fotos && b.fotos.count==3 && b.postales["cabana3"]==Data([4]))
    precondition(b.frase=="Prueba" && b.sello=="Brote" && b.color=="Bosque")
    let antes=api.solicitudes
    await b.sincronizar(api)
    precondition(api.solicitudes==antes+1)
    a.elegir("Original")
    b.elegir("Cambio")
    try a.asignar(nil,a:"cabana3")
    await a.sincronizar(api)
    let nuevo=movil("b")
    await nuevo.sincronizar(api)
    precondition(nuevo.frase=="Cambio" && nuevo.postales["cabana3"]==nil)
    precondition(api.datos["frase"]==Data("Original".utf8))
    nuevo.resolver(nuevo.diferencias["frase"]!, conservarLocal:true)
    await nuevo.sincronizar(api)
    await a.sincronizar(api)
    precondition(a.frase=="Cambio")
    a.elegir("Uno")
    api.alSubir={ a.elegir("Dos") }
    await a.sincronizar(api)
    await a.sincronizar(api)
    precondition(api.datos["frase"]==Data("Dos".utf8))
    nuevo.elegir("Tres")
    await nuevo.sincronizar(api)
    nuevo.resolver(nuevo.diferencias["frase"]!, conservarLocal:false)
    precondition(nuevo.frase=="Dos")
    a.quitarFoto()
    await a.sincronizar(api)
    await nuevo.sincronizar(api)
    precondition(nuevo.fotos.isEmpty)
}
try await controles()
"""
        with tempfile.TemporaryDirectory() as carpeta:
            r=subprocess.run(['swift','-swift-version','5','-'],cwd=Path(carpeta),input=fuente+doble,
                             capture_output=True,text=True,timeout=90)
            self.assertEqual(r.returncode,0,r.stderr[:1400])
    def test_albumes_privados_y_nombre(self):
        import plistlib
        info=plistlib.loads((P/'Marco/Info.plist').read_bytes())
        self.assertEqual(info['CFBundleDisplayName'],'Te amo y más')
        self.assertNotIn('NSPhotoLibraryUsageDescription',info)
        self.assertNotIn('PHAsset.fetchAssets', (P/'Marco/MarcoApp.swift').read_text())
        self.assertIn('permitePareja',(P/'Marco/Atlas.swift').read_text())
        self.assertIn('pin-lugar-muestra', (P/'Pruebas/Interfaz.swift').read_text())
    def test_recorrido(self):
        verificar(self.traza)
    def test_faltan_eventos(self):
        for i in range(8):
            with self.assertRaises(AssertionError):verificar(self.traza[:i])
    def test_no_acepta_estado_equivocado(self):
        for i in range(8):
            v=self.traza.copy()
            v[i]=v[(i+1)%8]
            with self.assertRaises(AssertionError):verificar(v)
    def test_la_tinta_debe_cargar(self):
        with self.assertRaises(AssertionError):verificar([s.replace('ink=true','ink=false') for s in self.traza])
    def test_sin_prueba_del_iphone_no_hay_aprobacion(self):
        r=dict(huella=huella(),Go='OK',Swift='OK',Pi='OK')
        r['acciones Swift']=self.traza
        self.assertFalse(valido(r))
        r['Interfaz iPhone']='OK'
        self.assertFalse(valido(r))
        r['acciones iPhone']=self.traza
        self.assertFalse(valido(r))
    def test_regresion_editor(self):
        caso=(P/'Pruebas/Interfaz.swift').read_text()
        self.assertLess(caso.index('lista-0'),caso.index('lista-90'))
        self.assertLess(caso.index('lista-90'),caso.index('tocar("subir")'))
        self.assertLess(caso.index('tocar("subir")'),caso.index('actual("Foto")'))
if __name__=='__main__':unittest.main()
