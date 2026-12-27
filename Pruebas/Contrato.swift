import Foundation
import ImageIO

@main struct Prueba {
  static func main() async throws {
    let host = URL(string: CommandLine.arguments[1])!
    precondition(host.host == "127.0.0.1")
    let api = Servicio(base: host)
    do {
      _ = try await api.estado()
      fatalError("Acceso sin código")
    } catch Problema.sesion {}
    guard let codigo = readLine(), codigo.count == 6 else { fatalError("Falta el código temporal") }
    let caido = Servicio(base: URL(string: "http://127.0.0.1:1")!)
    let encontrado = try await Servicio.buscar([caido, api])
    precondition(encontrado === api)
    do {
      _ = try await Servicio.buscar([caido])
      fatalError("Se aceptó un servidor ausente")
    } catch is URLError {}
    let inicio = try await api.vincular(codigo)
    let otraVez = try await Servicio.buscar([api, caido])
    precondition(otraVez === api)
    precondition(inicio.simulation && inicio.photos.count >= 2)
    let lectura = try await api.estado()
    precondition(inicio.revision == lectura.revision)
    let otro = Servicio(base: host)
    do {
      _ = try await otro.vincular(codigo)
      fatalError("Se reutilizó el código")
    } catch Problema.sesion {}
    let clave = UUID().uuidString
    let a = try await api.ordenar("next", clave: clave)
    let b = try await api.ordenar("next", clave: clave)
    precondition(a.current == b.current && a.current != inicio.current)
    let original = try Data(
      contentsOf: URL(fileURLWithPath: "Marco/Assets.xcassets/Paisaje.imageset/demo.jpg"))
    let ajuste = Ajustes(tono: "bold", encuadre: "contain", giro: 90, nombre: "Jardín")
    let t = Date()
    let (album, id) = try await api.guardar(original, ajuste)
    print("Preparar y enviar en local, ms", Int(-t.timeIntervalSinceNow * 1000))
    let (repetido, mismo) = try await api.guardar(original, ajuste)
    precondition(
      id == mismo && album.photos.count == inicio.photos.count + 1
        && repetido.photos.count == album.photos.count)
    let actual = try await api.ordenar("show", ["id": id])
    precondition(actual.current == id && !actual.playing && actual.actual?.name == "Jardín")
    for tipo in [Variante.photo, .thumb, .ink] {
      let data = try await api.imagen(id, tipo)
      let img = CGImageSourceCreateImageAtIndex(
        CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
      precondition(
        img.width == (tipo == .thumb ? 240 : 640) && img.height == (tipo == .thumb ? 144 : 384))
    }
    let fav = try await api.ordenar("favorite", ["id": id, "favorite": true])
    precondition(fav.actual?.favorite == true)
    let orden = try await api.ordenar("order", ["ids": Array(fav.photos.map(\.id).reversed())])
    precondition(orden.photos.first?.id == id)
    let config = try await api.ordenar(
      "settings", ["interval": 300, "shuffle": true, "quietStart": "22:00", "quietEnd": "07:00"])
    precondition(config.shuffle && config.quietEnd == "07:00")
    let play = try await api.ordenar("play")
    let pausa = try await api.ordenar("pause")
    precondition(play.playing && !pausa.playing)
    let fin = try await api.ordenar("delete", ["id": id])
    precondition(fin.photos.count == inicio.photos.count)
    do {
      _ = try await api.ordenar("refresh")
      fatalError("Refresco en simulación")
    } catch Problema.aviso(_) {}
    print(
      "OK · acceso, sesión, reintentos, carga, imágenes, favoritas, orden, descanso, reproducción, borrado y simulación"
    )
  }
}
