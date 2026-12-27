import Foundation
import CryptoKit
import ImageIO
import Security
import UniformTypeIdentifiers

struct Foto: Decodable, Identifiable, Equatable {
  let id, name, tone, fit: String
  let favorite: Bool
}

struct Album: Decodable {
  let photos: [Foto]
  let bajoVoltaje: Bool?
  let current, displayStatus, lastDisplayed: String
  let playing, simulation, shuffle: Bool
  let interval, revision, nextAt, freeMB: Int
  let quietStart, quietEnd: String
  var actual: Foto? { photos.first { $0.id == current } }
  var posicion: Int { (photos.firstIndex { $0.id == current } ?? -1) + 1 }
}

enum Problema: LocalizedError {
  case sesion, foto
  case aviso(String)
  var errorDescription: String? {
    switch self {
    case .sesion: return "Vuelve a vincular este iPhone con una invitación del marco."
    case .foto: return "No pude leer la foto. Comprueba que esté descargada en el iPhone."
    case .aviso(let mensaje): return mensaje
    }
  }
}

struct Ajustes {
  var tono = "bold"
  var encuadre = "cover"
  var giro = 0
  var nombre = ""
  var x = 0.5, y = 0.5
}

enum Variante: String { case photo, thumb, ink }

final class Servicio: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  static let nombre = URL(string: "https://marco.local:8443")!
  static let fija = URL(string: "https://192.168.50.20:8443")!
  static let directa = URL(string: "https://10.42.0.1:8443")!
  // Huella pública del certificado de esta Raspberry. Nunca se confía en una IP por sí sola.
  static let certificado = (Bundle.main.object(forInfoDictionaryKey: "MarcoCertificate") as? String ?? "").lowercased()
  let base: URL
  private let config: URLSessionConfiguration
  private var local: Bool { [Self.fija, Self.nombre, Self.directa].contains(base) }
  private let bloqueo = NSLock()
  private var autorizado = false
  var permitePareja: Bool { local && tieneSesion }
  var tieneSesion: Bool {
    if local { return bloqueo.withLock { autorizado } }
    return config.httpCookieStorage?.cookies(for: base)?.contains { $0.name == "marco" } == true
  }
  static func huella(_ datos: Data) -> String {
    SHA256.hash(data: datos).map { String(format: "%02x", $0) }.joined()
  }
  private static let acceso = NSLock()
  private func identidad() throws -> String {
    try Self.acceso.withLock {
      let cuenta: [String:Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.example.marco.vinculo",
        kSecAttrAccount as String: Self.certificado
      ]
      var consulta = cuenta
      consulta[kSecReturnData as String] = true
      consulta[kSecMatchLimit as String] = kSecMatchLimitOne
      var objeto: CFTypeRef?
      let resultado = SecItemCopyMatching(consulta as CFDictionary,&objeto)
      let secreto: Data
      if resultado == errSecSuccess, let valor = objeto as? Data, valor.count == 32 {
        secreto = valor
      } else if resultado == errSecItemNotFound {
        var bytes = [UInt8](repeating: 0,count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw Problema.sesion }
        secreto = Data(bytes)
        var item = cuenta
        item[kSecValueData as String] = secreto
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw Problema.aviso("Desbloquea el iPhone para guardar tu vínculo.") }
      } else { throw Problema.aviso("Desbloquea el iPhone para recuperar tu vínculo.") }
      let valor = secreto.map { String(format:"%02x",$0) }.joined()
      // Solo la huella pública para el alta inicial del teléfono principal. No concede acceso.
      #if os(iOS)
      if let dir = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first {
        let archivo = dir.appendingPathComponent("registro-marco.txt")
        let publico = Data(Self.huella(Data(valor.utf8)).utf8)
        if (try? Data(contentsOf: archivo)) != publico {
          try FileManager.default.createDirectory(at: dir,withIntermediateDirectories:true)
          try publico.write(to:archivo,options:[.atomic,.completeFileProtection])
        }
      }
      #endif
      return valor
    }
  }
  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    guard local, challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
      let trust = challenge.protectionSpace.serverTrust,
      let cadena = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let hoja = cadena.first,
      Self.huella(SecCertificateCopyData(hoja) as Data) == Self.certificado else {
      completionHandler(.cancelAuthenticationChallenge,nil)
      return
    }
    completionHandler(.useCredential, URLCredential(trust:trust))
  }
  private lazy var sesion = URLSession(configuration: config, delegate: self, delegateQueue: nil)
  private let cache = NSCache<NSURL, NSData>()
  init(base: URL = Servicio.nombre) {
    self.base = base
    config = .ephemeral
    config.timeoutIntervalForRequest = 8
    config.timeoutIntervalForResource = 70
    config.httpCookieAcceptPolicy = .always
    config.urlCache = nil
    config.allowsCellularAccess = false
    super.init()
    if local {
      config.httpCookieAcceptPolicy = .never
      config.httpShouldSetCookies = false
      config.urlCredentialStorage = nil
      config.connectionProxyDictionary = [:]
      _ = try? identidad()
    }
    _ = sesion
    cache.totalCostLimit = 12 * 1024 * 1024
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  private func enviar(_ pedido: URLRequest) async throws -> (Data, HTTPURLResponse) {
    var peticion = pedido
    if local {
      guard pedido.url?.host == base.host, pedido.url?.port == base.port, pedido.url?.scheme == "https" else {throw Problema.sesion}
      peticion.setValue("Bearer " + (try identidad()), forHTTPHeaderField:"Authorization")
    }
    let (data, raw) = try await sesion.data(for: peticion)
    guard let respuesta = raw as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    if respuesta.statusCode == 401 {
      if pedido.url?.path == "/api/state", !Task.isCancelled {
        cache.removeAllObjects()
        for c in config.httpCookieStorage?.cookies(for: base) ?? [] where c.name == "marco" {
          config.httpCookieStorage?.deleteCookie(c)
        }
        if local { SecItemDelete(Self.accesoRed as CFDictionary) }
        bloqueo.withLock { autorizado = false }
      }
      throw Problema.sesion
    }
    if respuesta.statusCode == 304 && pedido.url?.path == "/api/lugares" {return (data,respuesta)}
    guard respuesta.statusCode == 200 else {
      let mensaje = try? JSONDecoder().decode([String: String].self, from: data)
      throw Problema.aviso(mensaje?["error"] ?? "No se pudo completar la operación.")
    }
    if local { bloqueo.withLock { autorizado = true } }
    return (data, respuesta)
  }

  // Las sondas no envían el código ni la cookie a una dirección recién encontrada.
  private func responde() async -> Bool {
    var req = URLRequest(url: base.appendingPathComponent("api/state"), timeoutInterval: 2.8)
    req.httpShouldHandleCookies = false
    req.cachePolicy = .reloadIgnoringLocalCacheData
    guard let (data, respuesta) = try? await sesion.data(for: req),
      (respuesta as? HTTPURLResponse)?.statusCode == 401,
      let cuerpo = try? JSONDecoder().decode([String: String].self, from: data)
    else { return false }
    return cuerpo["error"] == "Vincula el celular"
  }

  static func buscar(_ opciones: [Servicio]) async throws -> Servicio {
    // La primera ruta autenticada por el certificado gana.
    guard !opciones.isEmpty else { throw URLError(.cannotFindHost) }
    let encontrado = await withTaskGroup(of: Servicio?.self,returning: Servicio?.self) { grupo in
      for opcion in opciones {
        grupo.addTask { await opcion.responde() ? opcion : nil }
      }
      for await opcion in grupo {
        if let opcion { grupo.cancelAll(); return opcion }
      }
      return nil
    }
    if let encontrado { return encontrado }
    try Task.checkCancellation()
    throw URLError(.cannotConnectToHost)
  }

  func estado() async throws -> Album {
    let pedido = URLRequest(url: base.appendingPathComponent("api/state"), timeoutInterval: 3)
    let (data, _) = try await enviar(pedido)
    return try JSONDecoder().decode(Album.self, from: data)
  }

  func vincular(_ codigo: String, persistir: Bool = false) async throws -> Album {
    guard local else { return try await publicar("pair", ["code": codigo, "remember": false]) }
    _ = try await solicitud("unir", "POST", ["code":codigo])
    return try await estado()
  }
  struct Vinculos: Decodable { let total: Int; let principal: Bool }
  struct Red: Decodable { let ssid: String; let clave: String }
  private func solicitud(_ ruta: String, _ metodo: String = "GET", _ campos: [String:String] = [:]) async throws -> Data {
    guard local else { throw Problema.sesion }
    var pedido = URLRequest(url:base.appendingPathComponent("api/" + ruta))
    pedido.httpMethod = metodo
    if metodo == "POST" {
      pedido.setValue("application/json",forHTTPHeaderField:"Content-Type")
      pedido.httpBody = try JSONEncoder().encode(campos)
    }
    return try await enviar(pedido).0
  }
  func vinculos() async throws -> Vinculos {
    try JSONDecoder().decode(Vinculos.self,from:await solicitud("vinculos"))
  }
  private static var accesoRed: [String:Any] {
    [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"org.example.marco.wifi",kSecAttrAccount as String:certificado]
  }
  static func redGuardada() -> Red? {
    var item = accesoRed
    item[kSecReturnData as String] = true
    var valor: CFTypeRef?
    guard SecItemCopyMatching(item as CFDictionary,&valor) == errSecSuccess, let data = valor as? Data else { return nil }
    return try? JSONDecoder().decode(Red.self,from:data)
  }
  private var fechaRed = Date.distantPast
  func recordarRed() async {
    let pendiente = bloqueo.withLock { Date().timeIntervalSince(fechaRed) > 300 }
    guard permitePareja, pendiente else { return }
    _ = try? await red()
  }
  func red() async throws -> Red {
    let datos = try await solicitud("red")
    let red = try JSONDecoder().decode(Red.self,from: datos)
    guard (8...63).contains(red.clave.utf8.count), red.ssid == "Marco-Local" else { throw URLError(.cannotParseResponse) }
    let estado = SecItemUpdate(Self.accesoRed as CFDictionary, [kSecValueData as String:datos] as CFDictionary)
    if estado == errSecItemNotFound {
      var item = Self.accesoRed
      item[kSecValueData as String] = datos
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      SecItemAdd(item as CFDictionary,nil)
    }
    bloqueo.withLock { fechaRed = Date() }
    return red
  }
  func invitar() async throws -> String {
    let datos = try await solicitud("invitar","POST")
    guard let codigo = try JSONDecoder().decode([String:String].self,from:datos)["code"],codigo.count==6 else { throw Problema.sesion }
    return codigo
  }
  func desvincular() async throws { _ = try await solicitud("desvincular","POST") }
  func listaLugares(etag: String?) async throws -> (Data, String?)? {
    guard permitePareja else {throw Problema.sesion}
    var req=URLRequest(url:base.appendingPathComponent("api/lugares"))
    if let etag { req.setValue(etag, forHTTPHeaderField:"If-None-Match") }
    let (bytes,r) = try await enviar(req)
    if r.statusCode == 304 {return nil}
    return (bytes,r.value(forHTTPHeaderField:"ETag"))
  }
  func fotoLugar(_ id:String, mini:Bool) async throws -> Data {
    guard permitePareja, id.utf8.count == 32, id.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {throw Problema.foto}
    let ruta = mini ? "mini/" : "foto/"
    let bytes = try await solicitud("lugares/" + ruta + id)
    guard bytes.count <= 8_388_608, bytes.starts(with:[0xff,0xd8]),
          mini || Self.huella(bytes).prefix(32)==id else {throw Problema.foto}
    return bytes
  }
  func leerPareja() async throws -> [String:String] {
    try JSONDecoder().decode([String:String].self,from:await solicitud("pareja"))
  }
  func leerDato(_ clave:String) async throws -> Data {
    try await solicitud("pareja/" + clave)
  }
  func subirDato(_ clave:String,_ dato:Data, anterior:String) async throws -> String {
    guard permitePareja else { throw Problema.sesion }
    var pedido = URLRequest(url:base.appendingPathComponent("api/pareja/" + clave), timeoutInterval:60)
    pedido.httpMethod = "PUT"
    pedido.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
    pedido.setValue(anterior,forHTTPHeaderField:"X-Previous-Version")
    pedido.httpBody = dato
    let (data,_) = try await enviar(pedido)
    guard let version = try JSONDecoder().decode([String:String].self,from:data)["version"], version == Self.huella(dato) else { throw URLError(.cannotParseResponse) }
    return version
  }
  func ordenar(_ accion: String, _ campos: [String: Any] = [:], clave: String = UUID().uuidString)
    async throws -> Album
  {
    var json = campos
    json["action"] = accion
    return try await publicar("action", json, clave: clave)
  }

  private func publicar(_ ruta: String, _ datos: [String: Any], clave: String? = nil) async throws
    -> Album
  {
    var pedido = URLRequest(url: base.appendingPathComponent("api/" + ruta))
    pedido.httpMethod = "POST"
    pedido.setValue("application/json", forHTTPHeaderField: "Content-Type")
    pedido.setValue(clave, forHTTPHeaderField: "Idempotency-Key")
    pedido.httpBody = try JSONSerialization.data(withJSONObject: datos)
    let (data, _) = try await enviar(pedido)
    return try JSONDecoder().decode(Album.self, from: data)
  }

  func imagen(_ id: String, _ tipo: Variante) async throws -> Data {
    let url = base.appendingPathComponent(tipo.rawValue).appendingPathComponent(id)
      .appendingPathExtension(tipo == .ink ? "png" : "jpg")
    if let hit = cache.object(forKey: url as NSURL) { return hit as Data }
    let (data, _) = try await enviar(URLRequest(url: url))
    cache.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
    return data
  }

  static func preparar(_ original: Data, limite: Int = 1920) throws -> Data {
    let opciones: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: limite,
    ]
    let data = NSMutableData()
    guard let fuente = CGImageSourceCreateWithData(original as CFData, nil),
      let imagen = CGImageSourceCreateThumbnailAtIndex(fuente, 0, opciones as CFDictionary),
      let destino = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw Problema.foto }
    CGImageDestinationAddImage(
      destino, imagen, [kCGImageDestinationLossyCompressionQuality: 0.91] as CFDictionary)
    guard CGImageDestinationFinalize(destino) else { throw Problema.foto }
    return data as Data
  }

  func guardar(_ original: Data, _ ajustes: Ajustes) async throws -> (Album, String) {
    let jpeg = try Self.preparar(original)
    let limite = UUID().uuidString
    var cuerpo = Data()
    func agregar(_ cadena: String) { cuerpo.append(contentsOf: cadena.utf8) }
    let campos = [
      "fit": ajustes.encuadre, "tone": ajustes.tono, "rotate": String(ajustes.giro),
      "name": ajustes.nombre, "x": String(ajustes.x), "y": String(ajustes.y),
    ]
    for (k, v) in campos {
      agregar(
        "--" + limite + "\r\nContent-Disposition: form-data; name=\"" + k + "\"\r\n\r\n" + v
          + "\r\n")
    }
    agregar(
      "--" + limite
        + "\r\nContent-Disposition: form-data; name=\"file\"; filename=\"foto.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"
    )
    cuerpo.append(jpeg)
    agregar("\r\n--" + limite + "--\r\n")
    var req = URLRequest(url: base.appendingPathComponent("api/upload"), timeoutInterval: 60)
    req.httpMethod = "POST"
    req.setValue("multipart/form-data; boundary=" + limite, forHTTPHeaderField: "Content-Type")
    req.httpBody = cuerpo
    let (data, respuesta) = try await enviar(req)
    guard let id = respuesta.value(forHTTPHeaderField: "X-Photo-ID") else {
      throw URLError(.badServerResponse)
    }
    return (try JSONDecoder().decode(Album.self, from: data), id)
  }
}
