import Foundation
import SwiftUI

@MainActor
final class Pareja: ObservableObject {
  private struct Preferencias: Codable {
    var frase = "Un recuerdo para los dos"
    var sello: String?
    var color: String?
  }
  @Published private(set) var portada: Data?
  @Published private var memorias: [String: Data] = [:]
  private var clavesMemorias: [String] { ["memoria1", "memoria2"].filter { memorias[$0] != nil } }
  var otras: [Data] { clavesMemorias.compactMap { memorias[$0] } }
  var fotos: [Data] { [portada].compactMap { $0 } + otras }

  func intercambiar(_ indice: Int) throws {
    guard clavesMemorias.indices.contains(indice) else { return }
    let clave = clavesMemorias[indice]
    guard let nueva = memorias[clave] else { return }
    let anterior = portada
    try escribirFoto(anterior, clave)
    do {
      try escribirFoto(nueva, "portada")
    } catch {
      try? escribirFoto(nueva, clave)
      throw error
    }
    marcar([clave, "portada"])
  }

  func agregarMemoria(_ datos: Data) throws {
    guard let clave = ["memoria1", "memoria2"].first(where: { memorias[$0] == nil }) else {
      throw Problema.foto
    }
    try escribirFoto(datos, clave)
    marcar([clave])
  }
  @Published private var valores = Preferencias()
  var frase: String { valores.frase }
  var sello: String { valores.sello ?? "Abrazo" }
  var color: String { valores.color ?? "Acento" }
  static let colores = ["Acento", "Bosque", "Cacao"]
  func elegirColor(_ nombre: String) {
    guard Self.colores.contains(nombre) else { return }
    valores.color = nombre
    persistir("color")
  }
  static let sellos = ["Abrazo", "Besito", "Brote", "Carta", "Latido"]
  func elegirSello(_ nombre: String) {
    guard Self.sellos.contains(nombre) else { return }
    valores.sello = nombre
    persistir("sello")
  }
  @Published private(set) var postales: [String: Data] = [:]
  func asignar(_ data: Data?, a clave: String) throws {
    guard Momento.todos.contains(where: { $0.claves.contains(clave) }) else { throw Problema.foto }
    let nombre = "postal-" + clave
    try escribirFoto(data, nombre)
    marcar([nombre])
  }

  private let carpeta: URL?
  private var ajustes: URL? { carpeta?.appendingPathComponent("tema.json") }
  private var control: URL? { carpeta?.appendingPathComponent("versiones.json") }
  private static let textos = ["frase", "sello", "color"]
  private static let imagenes = ["portada", "memoria1", "memoria2"] +
    Momento.todos.flatMap(\.claves).map { "postal-" + $0 }
  private static let claves = textos + imagenes

  // Cada campo avanza por separado. Una baja se transmite como dato vacío y
  // conserva su versión para no resucitar una foto al reconectar otro teléfono.
  private struct Registro: Codable {
    var versiones: [String: String] = [:]
    var pendientes: Set<String> = []
  }
  private var registro = Registro()
  private var ocupado = false
  private var faltaGuardar = false
  struct Diferencia: Identifiable {
    let id: String
    let version: String
    let dato: Data
    var titulo: String {
      switch id {
      case "frase": return "Frase"
      case "color": return "Color"
      case "sello": return "Sello"
      case "portada": return "Portada"
      case "memoria1": return "Segunda foto"
      case "memoria2": return "Tercera foto"
      default:
        let clave = String(id.dropFirst(7))
        guard let m = Momento.todos.first(where: { $0.claves.contains(clave) }) else { return "Foto" }
        return m.titulo + (m.claves.count > 1 ? " · Foto " + String((m.claves.firstIndex(of: clave) ?? 0) + 1) : "")
      }
    }
  }
  @Published private(set) var diferencias: [String: Diferencia] = [:]
  @Published private(set) var estado = "Se sincronizará al conectar con el marco."
  var ensayo: Bool { carpeta == nil }

  init(ensayo: Bool) {
    guard !ensayo, var dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Nosotros", isDirectory: true)
    else { carpeta = nil; return }
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var atributos = URLResourceValues()
      atributos.isExcludedFromBackup = true
      try dir.setResourceValues(atributos)
      carpeta = dir
    } catch { carpeta = nil; return }
    if let ajustes, let bytes = try? Data(contentsOf: ajustes),
      let leidos = try? JSONDecoder().decode(Preferencias.self, from: bytes) { valores = leidos }
    for clave in Self.imagenes {
      if let bytes = try? Data(contentsOf: dir.appendingPathComponent(clave + ".jpg")) {
        ponerFoto(bytes, clave)
      }
    }
    if let control, let bytes = try? Data(contentsOf: control),
       let guardado = try? JSONDecoder().decode(Registro.self, from: bytes) {
      registro = guardado
    } else {
      // Migración de la versión local. Un teléfono vacío recibe primero la
      // personalización existente sin imponer su tema por defecto.
      registro.pendientes = Set(Self.imagenes.filter { !dato($0).isEmpty })
      if frase != Preferencias().frase { registro.pendientes.insert("frase") }
      if valores.sello != nil { registro.pendientes.insert("sello") }
      if valores.color != nil { registro.pendientes.insert("color") }
      guardarRegistro()
    }
  }

  private func guardarRegistro() {
    guard let control else { return }
    do {
      try JSONEncoder().encode(registro).write(to: control, options: [.atomic, .completeFileProtection])
      faltaGuardar = false
    } catch {
      faltaGuardar = true
      estado = "No se pudo guardar el estado de sincronización. Revisa el espacio disponible."
    }
  }
  private func marcar(_ claves: [String]) {
    guard carpeta != nil else { return }
    registro.pendientes.formUnion(claves)
    estado = "Cambios pendientes de sincronizar."
    guardarRegistro()
  }
  private func persistir(_ clave: String) {
    guard let ajustes else { return }
    do {
      try JSONEncoder().encode(valores).write(to: ajustes, options: [.atomic, .completeFileProtection])
      marcar([clave])
    } catch { estado = "No se pudo guardar el cambio en este dispositivo." }
  }

  func elegir(_ frase: String) {
    let texto = frase.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    valores.frase = texto.isEmpty ? Preferencias().frase : String(texto.prefix(72))
    persistir("frase")
  }
  func guardarFoto(_ bytes: Data) throws {
    try escribirFoto(bytes, "portada")
    marcar(["portada"])
  }
  func quitarFoto() {
    for clave in ["portada", "memoria1", "memoria2"] where !dato(clave).isEmpty {
      do {
        try escribirFoto(nil, clave)
        marcar([clave])
      } catch { estado = "No se pudo quitar una de las fotos." }
    }
  }

  private func ponerFoto(_ data: Data?, _ clave: String) {
    switch clave {
    case "portada": portada = data
    case "memoria1", "memoria2": memorias[clave] = data
    default: postales[String(clave.dropFirst(7))] = data
    }
  }
  private func escribirFoto(_ data: Data?, _ clave: String) throws {
    guard Self.imagenes.contains(clave) else { throw Problema.foto }
    if let carpeta {
      let url = carpeta.appendingPathComponent(clave + ".jpg")
      if let data {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
      } else if FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.removeItem(at: url)
      }
    }
    ponerFoto(data, clave)
  }
  func dato(_ clave: String) -> Data {
    switch clave {
    case "frase": return Data(frase.utf8)
    case "sello": return Data(sello.utf8)
    case "color": return Data(color.utf8)
    case "portada": return portada ?? Data()
    case "memoria1", "memoria2": return memorias[clave] ?? Data()
    default: return postales[String(clave.dropFirst(7))] ?? Data()
    }
  }
  private func adoptar(_ remoto: Diferencia) throws {
    let clave = remoto.id, bytes = remoto.dato
    if Self.textos.contains(clave) {
      guard let texto = String(data: bytes, encoding: .utf8), let ajustes else { throw Problema.foto }
      var copia = valores
      switch clave {
      case "frase":
        guard texto.count <= 72 else { throw Problema.foto }
        copia.frase = texto.isEmpty ? Preferencias().frase : texto
      case "sello":
        guard texto.isEmpty || Self.sellos.contains(texto) else { throw Problema.foto }
        copia.sello = texto.isEmpty ? nil : texto
      default:
        guard texto.isEmpty || Self.colores.contains(texto) else { throw Problema.foto }
        copia.color = texto.isEmpty ? nil : texto
      }
      try JSONEncoder().encode(copia).write(to: ajustes, options: [.atomic, .completeFileProtection])
      valores = copia
    } else {
      guard bytes.isEmpty || imagen(bytes) != nil else { throw Problema.foto }
      try escribirFoto(bytes.isEmpty ? nil : bytes, clave)
    }
  }
  private func confirmar(_ clave: String, version: String, pendiente: Bool) {
    registro.versiones[clave] = version
    if pendiente { registro.pendientes.insert(clave) }
    else { registro.pendientes.remove(clave) }
    if diferencias[clave] != nil { diferencias[clave] = nil }
    guardarRegistro()
  }
  func resolver(_ opcion: Diferencia, conservarLocal: Bool) {
    guard diferencias[opcion.id]?.version == opcion.version else { return }
    do {
      if !conservarLocal { try adoptar(opcion) }
      confirmar(opcion.id, version: opcion.version, pendiente: conservarLocal)
      if !faltaGuardar { estado = "Se comprobará el cambio al conectar con el marco." }
    } catch { estado = "No se pudo aplicar la versión compartida." }
  }

  func sincronizar(_ api: Servicio) async {
    guard carpeta != nil, api.permitePareja, !ocupado, !Task.isCancelled else { return }
    ocupado = true
    defer { ocupado = false }
    if faltaGuardar { guardarRegistro() }
    guard !faltaGuardar else { return }
    do {
      let remoto = try await api.leerPareja()
      var fallo = false
      for clave in Self.claves {
        guard !Task.isCancelled, api.permitePareja, !faltaGuardar else { return }
        let base = registro.versiones[clave] ?? ""
        let actual = remoto[clave] ?? ""
        let local = dato(clave)
        do {
          if actual != base {
            // Una ausencia de clave no equivale a una eliminación confirmada.
            guard !actual.isEmpty else { fallo = true; continue }
            if diferencias[clave]?.version == actual { continue }
            let recibido = try await api.leerDato(clave)
            guard !Task.isCancelled, api.permitePareja else { return }
            // Durante el await se pudo editar o resolver esta clave.
            guard (registro.versiones[clave] ?? "") == base, dato(clave) == local else { continue }
            let opcion = Diferencia(id: clave, version: actual, dato: recibido)
            if recibido != local {
              if registro.pendientes.contains(clave) {
                diferencias[clave] = opcion
                continue
              }
              try adoptar(opcion)
            }
            confirmar(clave, version: actual, pendiente: false)
          } else if registro.pendientes.contains(clave) {
            let nueva = try await api.subirDato(clave, local, anterior: base)
            guard !nueva.isEmpty else { fallo = true; continue }
            // Conservar una edición local que llegó mientras se subía la anterior.
            confirmar(clave, version: nueva, pendiente: dato(clave) != local)
          }
        } catch is URLError { throw URLError(.networkConnectionLost) }
          catch { fallo = true }
      }
      guard !faltaGuardar else { return }
      let nuevo = !diferencias.isEmpty ? "Hay cambios distintos en los dos teléfonos."
        : fallo || !registro.pendientes.isEmpty ? "Quedan cambios por sincronizar."
        : "Sincronizado con el marco."
      if nuevo != estado { estado = nuevo }
    } catch {
      if !Task.isCancelled { estado = "Volveremos a sincronizar al recuperar la conexión." }
    }
  }
}

struct FirmaPareja: View {
  @EnvironmentObject var pareja: Pareja
  @Binding var editar: Bool
  var body: some View {
    HStack(spacing: 10) {
      Button { editar = true } label: {
        ZStack(alignment: .bottomTrailing) {
          if pareja.fotos.isEmpty {
            Text("♡").font(.system(.title3, design: .serif, weight: .medium))
              .foregroundStyle(Color("Acento")).frame(width: 58, height: 58)
              .background(Color("Acento").opacity(0.09), in: Circle())
          } else {
            let fotos = pareja.fotos
            ZStack {
              ForEach(Array(fotos.indices.reversed()), id: \.self) { i in
                if let foto = imagen(fotos[i]) {
                  foto.resizable().scaledToFill().frame(width: 54, height: 65)
                    .clipped().padding(2).background(.background)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.17), radius: 2, y: 1)
                    .rotationEffect(.degrees(i == 0 ? -6 : (i == 1 ? 8 : 15)))
                    .offset(x: CGFloat(i) * 10 - CGFloat(fotos.count - 1) * 5)
                }
              }
            }.frame(width: fotos.count == 1 ? 68 : 84, height: 74)
          }
          Image(systemName: "pencil.circle.fill").symbolRenderingMode(.palette)
            .foregroundStyle(.background, Color("Acento")).font(.title3)
        }
      }.buttonStyle(.plain).accessibilityLabel("Personalizar nuestra historia")
        .accessibilityIdentifier("nosotros")
      VStack(alignment: .leading, spacing: 3) {
        Text("Nuestro álbum").font(.system(.title2, design: .serif, weight: .semibold))
          .foregroundStyle(Color("Cacao"))
          .lineLimit(1).minimumScaleFactor(0.8)
        HStack(spacing: 4) {
          Text(pareja.frase).accessibilityIdentifier("frase-pareja").lineLimit(2)
        }.font(.subheadline).foregroundStyle(Color("Bosque"))
      }.frame(maxWidth: .infinity, alignment: .leading)
      Image(pareja.sello).renderingMode(.original).resizable().scaledToFit()
        .frame(width: pareja.sello == "Abrazo" ? 74 : 48, height: 56)
        .accessibilityLabel(pareja.sello).accessibilityIdentifier("sello-actual")
    }.padding(.horizontal, 16).padding(.vertical, 12)
      .contentShape(Rectangle()).onTapGesture { editar = true }
  }
}
