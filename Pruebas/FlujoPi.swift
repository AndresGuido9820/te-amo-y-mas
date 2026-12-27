import Foundation
import ImageIO

// Contraprueba por red sin interfaz. No sustituye el recorrido con XCUITest.
@main struct FlujoPi {
  static func main() async throws {
    let servidor = Servicio(base: URL(string: "http://192.168.50.20:18089")!)
    let arranque = try await servidor.vincular("000000")
    precondition(arranque.simulation && arranque.current == "demo" && arranque.photos.count == 3)
    let t = Date()
    let mar = try await servidor.ordenar("next")
    precondition(mar.actual?.name == "Mar Caribe")
    print("Siguiente por Wi-Fi en ms", Int(-t.timeIntervalSinceNow * 1000))
    let bytes = try await servidor.imagen(mar.current, .ink)
    guard let imagen = CGImageSourceCreateWithData(bytes as CFData, nil),
      let cg = CGImageSourceCreateImageAtIndex(imagen, 0, nil), cg.width == 640, cg.height == 384
    else { fatalError("Trama inválida") }
    let fav = try await servidor.ordenar("favorite", ["id": mar.current, "favorite": true])
    precondition(fav.actual?.favorite == true)
    let inicio = try await servidor.ordenar("play")
    let fin = try await servidor.ordenar("pause")
    precondition(inicio.playing && !fin.playing)
    let config = try await servidor.ordenar(
      "settings", ["interval": 300, "shuffle": true, "quietStart": "", "quietEnd": ""])
    precondition(config.shuffle)
    let jpeg = try Data(contentsOf: URL(fileURLWithPath: "Pruebas/Muestra.jpg"))
    let subida = Date()
    let (album, id) = try await servidor.guardar(
      jpeg, Ajustes(tono: "bold", encuadre: "contain", giro: 90, nombre: "Foto"))
    precondition(album.photos.count == 4)
    print("Preparación, subida y conversión en Pi en ms", Int(-subida.timeIntervalSinceNow * 1000))
    let foto = try await servidor.ordenar("show", ["id": id])
    precondition(foto.current == id && foto.actual?.name == "Foto")
    let anterior = try await servidor.ordenar("prev")
    let relectura = try await servidor.estado()
    precondition(
      anterior.current == "jardin" && relectura.current == anterior.current && relectura.simulation)
    print("OK · trama, favoritas, reproducción, carga y lectura final desde la Pi")
  }
}
