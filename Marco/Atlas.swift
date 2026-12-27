import SwiftUI
import ImageIO

struct FotoLugar: Codable, Identifiable, Hashable {
  let id, fecha: String
}
struct Sitio: Codable, Identifiable, Hashable {
  let id, nombre: String
  let lat, lon: Double?
  let fotos: [FotoLugar]
}
private struct Catalogo: Codable {
  let sitios: [Sitio]
  static func validar(_ data: Data) throws -> [Sitio] {
    let sitios = try JSONDecoder().decode(Self.self, from: data).sitios
    guard Set(sitios.map(\.id)).count == sitios.count,
      sitios.allSatisfy({ sitio in
        guard !sitio.id.isEmpty, !sitio.nombre.isEmpty, !sitio.fotos.isEmpty,
              Set(sitio.fotos.map(\.id)).count == sitio.fotos.count,
              (sitio.lat == nil) == (sitio.lon == nil),
              abs(sitio.lat ?? 0) <= 90, abs(sitio.lon ?? 0) <= 180 else {return false}
        return sitio.fotos.allSatisfy { f in
          f.id.utf8.count == 32 && f.id.allSatisfy { $0.isHexDigit && !$0.isUppercase }
        }
      }) else { throw Problema.foto }
    return sitios
  }
}

struct EntradaLugares: View {
  @EnvironmentObject var marco: Marco
  var body: some View {
    Button { marco.mostrandoLugares = true } label: {
      Label("Lugares", systemImage:"map.fill")
        .font(.subheadline.weight(.semibold)).frame(minHeight:44).fixedSize()
    }.buttonStyle(.plain).foregroundStyle(Color("Bosque")).accessibilityIdentifier("lugares")
  }
}

@MainActor final class Atlas: ObservableObject {
  @Published private(set) var sitios:[Sitio] = []
  @Published private(set) var descargando = false
  @Published private(set) var revision = 0
  @Published private(set) var pendientes = 0
  @Published private(set) var avance = 0
  @Published private(set) var recuperando = false
  @Published private(set) var avisoFoto: String?
  @Published private(set) var mensaje: String?
  @Published private(set) var directa = false
  private weak var marco: Marco?
  var sinRed: Bool {marco?.sinRed ?? true}
  private var version: String?
  private var ocupado = false
  private var carpeta: URL?
  private let cache = NSCache<NSString, NSData>()
  init(ensayo:Bool) {
    cache.totalCostLimit = 18 * 1024 * 1024
    if ensayo {
      #if DEBUG
      directa = true
      sitios = [Sitio(id:"muestra", nombre:"Paseo entre árboles",lat:0.01,lon:0.02,
                       fotos:[FotoLugar(id:"bosque",fecha:"2001-01-01"),FotoLugar(id:"mar",fecha:"2001-01-02")]),
                Sitio(id:"ciudad", nombre:"Luces de diciembre",lat:0.02,lon:0.01,
                       fotos:[FotoLugar(id:"luces",fecha:"2001-01-03")])]
      #endif
      return
    }
    do {
      var destino = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        .appendingPathComponent("Lugares",isDirectory:true)
      try FileManager.default.createDirectory(at:destino,withIntermediateDirectories:true)
      var atributos=URLResourceValues()
      atributos.isExcludedFromBackup = true
      try destino.setResourceValues(atributos)
      carpeta=destino
      if let bytes=try? Data(contentsOf:destino.appendingPathComponent("indice.json")),
         let guardados=try? Catalogo.validar(bytes) {
        sitios=guardados
        version="\"" + Servicio.huella(bytes) + "\""
      }
    } catch { mensaje = "No hay espacio disponible para los álbumes." }
  }
  func conectar(_ m: Marco) {
    marco=m
    guard carpeta != nil else {return}
    if sinRed && mensaje==nil {
      mensaje = sitios.isEmpty ? "Conecta el iPhone a Marco-Local o al Wi-Fi de casa para descargar las fotos." : "Puedes abrir los recuerdos guardados. Los cambios se sincronizarán al volver a conectar."
    }
  }
  func reintentar(_ foto: FotoLugar? = nil) async {
    guard let m=marco, !recuperando else {return}
    recuperando=true
    defer {recuperando=false}
    avisoFoto=nil
    if m.sinRed || m.album == nil { await m.actualizar(buscar:true) }
    guard m.api.permitePareja, !m.sinRed, m.album != nil else {
      let aviso = m.sinRed ? "No pude conectar con el marco. Revisa el Wi-Fi del iPhone." : "Vincula este iPhone para descargar fotos."
      if foto == nil {mensaje=aviso} else {avisoFoto=aviso}
      return
    }
    if let f=foto {
      do {
        guard let url=ruta(f,false) else {throw Problema.foto}
        let bytes=try await m.api.fotoLugar(f.id,mini:false)
        guard Self.valida(bytes) else {throw Problema.foto}
        try bytes.write(to:url,options:[.atomic,.completeFileProtection])
        cache.removeObject(forKey:url.lastPathComponent as NSString)
        revision += 1
      } catch {avisoFoto=Self.explicacion(error)}
    } else { await sincronizar(m) }
  }
  private static func explicacion(_ error:Error) -> String {
    if let e=error as? URLError {
      if e.code == .timedOut {return "El marco tardó demasiado. Acércate al Wi-Fi y vuelve a intentar."}
      return "Se interrumpió la conexión. Las fotos guardadas siguen disponibles."
    }
    if let e=error as? CocoaError {
      return e.code == .fileWriteOutOfSpace ? "Libera espacio en el iPhone para guardar las fotos." : "No se pudo guardar la copia. Desbloquea el iPhone y vuelve a intentar."
    }
    if let e=error as? Problema {return e.localizedDescription}
    return "No se pudo leer el álbum del marco. Vuelve a intentarlo."
  }
  nonisolated private static func valida(_ bytes:Data) -> Bool {
    guard let origen=CGImageSourceCreateWithData(bytes as CFData,nil) else {return false}
    return CGImageSourceGetStatus(origen) == .statusComplete && CGImageSourceGetCount(origen)>0
  }
  private func ruta(_ f:FotoLugar,_ mini:Bool) -> URL? {
    carpeta?.appendingPathComponent((mini ? "mini-" : "foto-") + f.id + ".jpg")
  }
  private func datos(_ f:FotoLugar, mini:Bool) -> Data? {
    guard let url=ruta(f,mini) else {return nil}
    let key=url.lastPathComponent as NSString
    if let d=cache.object(forKey:key) { return d as Data }
    guard let bytes=try? Data(contentsOf:url,options:.mappedIfSafe) else {return nil}
    guard Self.valida(bytes) else {return nil}
    cache.setObject(bytes as NSData,forKey:key,cost:bytes.count)
    return bytes
  }
  func imagen(_ foto:FotoLugar,mini:Bool) -> Image? {
    #if DEBUG
    if carpeta == nil && Marco.ensayo { return Image("Paisaje") }
    #endif
    guard let data = datos(foto,mini:mini) ?? (mini ? nil : datos(foto,mini:true)) else {return nil}
    #if os(iOS)
    return UIImage(data:data).map(Image.init(uiImage:))
    #else
    return NSImage(data:data).map(Image.init(nsImage:))
    #endif
  }
  func agregar(_ foto:FotoLugar,sitio:Sitio) async throws {
    guard let m=marco, m.album != nil, !m.sinRed, m.api.permitePareja else {
      throw Problema.aviso("Conéctate al marco para añadir esta foto.")
    }
    guard let bytes=datos(foto,mini:false) else { throw Problema.aviso("La foto aún se está descargando.") }
    var opciones=PreferenciasLocales.actual.ajustes
    opciones.nombre = sitio.nombre + " · " + foto.fecha
    let ok = await m.hacer("Añadiendo…") { m.album = try await m.api.guardar(bytes, opciones).0 }
    if !ok { throw Problema.aviso("No se pudo añadir la foto. Intenta otra vez.") }
  }

  func sincronizar(_ m:Marco) async {
    guard let dir=carpeta, !ocupado, m.api.permitePareja, !Task.isCancelled else {return}
    marco=m
    let api=m.api
    let red=api.base==Servicio.directa
    if directa != red { directa=red }
    ocupado=true
    defer { ocupado=false; if descargando {descargando=false} }
    do {
      let cambio = try await api.listaLugares(etag:version)
      let nuevos: [Sitio]
      if let (data,_) = cambio {
        nuevos=try Catalogo.validar(data)
        guard !nuevos.isEmpty || sitios.isEmpty else {
          mensaje="El marco no devolvió los álbumes. Conservamos los guardados en el iPhone."
          return
        }
      } else { nuevos=sitios }
      var faltan:[(FotoLugar,Bool)]=[]
      let orden=nuevos.compactMap{$0.fotos.first}+nuevos.flatMap{ Array($0.fotos.dropFirst()) }
      for mini in [true,false] {
        var vistos=Set<String>()
        for f in orden where vistos.insert(f.id).inserted {
          if let url=ruta(f,mini), !FileManager.default.fileExists(atPath:url.path) { faltan.append((f,mini)) }
        }
      }
      if !faltan.isEmpty {
        descargando=true
        mensaje=nil
        pendientes=faltan.count
        avance=0
      }
      // El índice activo no se reemplaza hasta disponer de todas las imágenes.
      // Los archivos confirmados sirven para retomar el lote después de una caída.
      for i in stride(from:0,to:faltan.count,by:4) {
        try Task.checkCancellation()
        guard m.api === api && !m.sinRed else {throw URLError(.networkConnectionLost)}
        try await withThrowingTaskGroup(of:Void.self) { grupo in
          for (f,mini) in faltan[i..<min(i+4,faltan.count)] {
            guard let url=ruta(f,mini) else {throw Problema.foto}
            grupo.addTask {
              let data=try await api.fotoLugar(f.id,mini:mini)
              guard Self.valida(data) else {throw Problema.foto}
              try Task.checkCancellation()
              try data.write(to:url,options:[.atomic,.completeFileProtection])
            }
          }
          try await grupo.waitForAll()
        }
        avance=min(i+4,faltan.count)
        revision += 1
      }
      try Task.checkCancellation()
      if let (data,etag)=cambio {
        try data.write(to:dir.appendingPathComponent("indice.json"),options:[.atomic,.completeFileProtection])
        sitios=nuevos
        version=etag
        let actuales=Set(nuevos.flatMap(\.fotos).map(\.id))
        for f in (try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)) ?? [] {
          if f.pathExtension=="jpg", !actuales.contains(String(f.deletingPathExtension().lastPathComponent.dropFirst(5))) {
            try? FileManager.default.removeItem(at:f)
          }
        }
        cache.removeAllObjects()
      }
      if mensaje != nil {mensaje=nil}
    } catch is CancellationError {} catch {
      if !Task.isCancelled { mensaje=Self.explicacion(error) }
    }
  }
}
