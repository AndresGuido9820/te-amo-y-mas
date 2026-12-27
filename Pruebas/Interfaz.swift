import XCTest

@MainActor final class Interfaz: XCTestCase {
  func testSinRed() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["-MarcoEnsayo", "-MarcoSinRed", "-AppleLanguages", "(es)", "-AppleLocale", "es_CO"]
    app.launch()
    let buscar = app.buttons["buscar-marco"]
    XCTAssertTrue(buscar.waitForExistence(timeout: 12))
    XCTAssertFalse(app.secureTextFields["codigo"].exists)
    buscar.tap()
    XCTAssertTrue(buscar.wait(for: \.isEnabled, toEqual: true, timeout: 8))
    XCTAssertEqual(app.staticTexts["estado-conexion"].label, "Sin conexión")
    XCTAssertTrue(app.buttons["momentos"].isHittable)
    XCTAssertFalse(app.secureTextFields["codigo"].exists)
    let captura = XCTAttachment(screenshot: app.screenshot())
    captura.name = "Sin conexión"
    captura.lifetime = .keepAlways
    add(captura)
    func pulsarLugar(_ id:String) {
      let elemento=app.buttons[id].firstMatch
      guard elemento.waitForExistence(timeout:8), elemento.wait(for: \.isHittable,toEqual:true,timeout:6) else {
        XCTFail("Falta el control de lugares " + id)
        return
      }
      elemento.tap()
    }
    pulsarLugar("lugares")
    XCTAssertTrue(app.buttons["sitio-muestra"].firstMatch.waitForExistence(timeout:8))
    let plano = XCTAttachment(screenshot:app.screenshot())
    plano.name = "Lugares"
    plano.lifetime = .keepAlways
    add(plano)
    pulsarLugar("pin-lugar-muestra")
    pulsarLugar("foto-lugar-bosque")
    pulsarLugar("foto-lugar-siguiente")
    XCTAssertTrue(app.staticTexts["2 de 2"].waitForExistence(timeout:5))
    pulsarLugar("cerrar-foto-lugar")
    pulsarLugar("volver-sitios")
    pulsarLugar("sitio-ciudad")
    XCTAssertTrue(app.buttons["foto-lugar-luces"].firstMatch.waitForExistence(timeout:6))
    pulsarLugar("volver-sitios")
    pulsarLugar("cerrar-lugares")
  }

  func testControlDelMarco() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["-MarcoEnsayo", "-AppleLanguages", "(es)", "-AppleLocale", "es_CO"]
    app.launch()
    func buscar(_ elemento: XCUIElement, _ segundos: TimeInterval = 12) {
      XCTAssertTrue(elemento.waitForExistence(timeout: segundos), elemento.description)
    }
    func tocar(_ nombre: String) {
      let b = app.buttons[nombre].firstMatch
      buscar(b)
      XCTAssertTrue(b.wait(for: \.isEnabled, toEqual: true, timeout: 8), nombre)
      // Una miniatura parcialmente visible admite toques aunque su centro quede fuera.
      if nombre.hasPrefix("foto-") && b.frame.maxY > app.frame.maxY - 32 {
        app.swipeUp()
      } else if !b.isHittable {
        if b.frame.midY > app.frame.midY { app.swipeUp() } else { app.swipeDown() }
      }
      XCTAssertTrue(b.wait(for: \.isHittable, toEqual: true, timeout: 8), nombre)
      // XCTest a veces calcula (-1,-1) en un ScrollView. Usa el centro real del botón.
      let marco = b.frame
      let punto = CGPoint(x:marco.midX,y:marco.midY)
      XCTAssertTrue(app.frame.contains(punto),nombre)
      app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0))
        .withOffset(CGVector(dx:punto.x-app.frame.minX,dy:punto.y-app.frame.minY)).tap()
    }
    func actual(_ nombre: String) {
      let titulo = app.staticTexts["actual"]
      buscar(titulo)
      XCTAssertTrue(titulo.wait(for: \.label, toEqual: nombre, timeout: 10))
    }
    func avanzarMomento() {
      // La flecha está fija fuera del ScrollView. Deslizar la postal no la descubre.
      // Si iOS interrumpe la prueba, recuperar la misma sesión una sola vez.
      var reactivada = false
      for _ in 0..<5 {
        let estado = app.state
        if !reactivada && (estado == .runningBackground || estado == .runningBackgroundSuspended) {
          app.activate()
          reactivada = true
        }
        guard app.wait(for: .runningForeground, timeout: 3) else { continue }
        let flecha = app.buttons["momento-siguiente"].firstMatch
        guard flecha.waitForExistence(timeout: 1),
              flecha.isEnabled,
              flecha.isHittable || flecha.wait(for: \.isHittable, toEqual: true, timeout: 2)
        else { continue }
        let marco = flecha.frame
        guard !marco.isEmpty, app.frame.contains(CGPoint(x: marco.midX, y: marco.midY)),
              app.state == .runningForeground, flecha.isEnabled, flecha.isHittable
        else { continue }
        flecha.tap()
        // TabView puede precargar la postal siguiente antes de que cambie la selección.
        buscar(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "2 de [0-9]+")).firstMatch)
        return
      }
      XCTFail("momento-siguiente debe estar visible, habilitado y accesible en primer plano")
    }
    func capturar(_ titulo: String) {
      let imagen = XCTAttachment(screenshot: app.screenshot())
      imagen.name = titulo
      imagen.lifetime = .keepAlways
      add(imagen)
    }
    let codigo = app.secureTextFields["codigo"]
    buscar(codigo, 30)
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
    XCTAssertTrue(codigo.wait(for: \.isHittable, toEqual: true, timeout: 8))
    codigo.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
    codigo.typeText("000000")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:5), "El teclado oculta Vincular")
    tocar("vincular")
    buscar(app.staticTexts["Álbum de prueba"])
    actual("Cordillera")
    capturar("Inicio")
    tocar("momentos")
    buscar(app.staticTexts["postal-cabana"])
    capturar("La montaña")
    avanzarMomento()
    buscar(app.staticTexts["postal-isla"])
    capturar("La isla")
    tocar("cerrar-momentos")
    actual("Cordillera")
    probarNosotros(app)
    capturar("Personalización")
    tocar("conexion")
    buscar(app.staticTexts["estado-conexion"])
    tocar("buscar-marco")
    XCTAssertTrue(app.buttons["buscar-marco"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
    buscar(app.descendants(matching: .any)["comprobada"].firstMatch)
    XCTAssertEqual(app.staticTexts["estado-conexion"].label, "Conectado")
    capturar("Conexión")
    tocar("cerrar-conexion")
    actual("Cordillera")
    let siguiente = app.buttons["Siguiente"].firstMatch
    buscar(siguiente)
    XCTAssertGreaterThanOrEqual(siguiente.frame.height,44)
    XCTAssertFalse(siguiente.frame.intersects(app.buttons["principal"].firstMatch.frame))
    tocar("Siguiente")
    XCTAssertFalse(app.buttons["Listo"].firstMatch.exists,"Siguiente abrió el detalle")
    actual("Mar Caribe")
    tocar("Ver tinta")
    buscar(app.buttons["Ver foto"])
    let imagen = app.descendants(matching: .any)["principal"].firstMatch
    buscar(imagen)
    let carga = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == 'ink'"), object: imagen)
    XCTAssertEqual(XCTWaiter.wait(for: [carga], timeout: 10), .completed)
    capturar("Tinta")
    tocar("Marcar favorita")
    buscar(app.buttons["Quitar de favoritas"])
    tocar("Reproducir")
    tocar("Pausar")
    buscar(app.buttons["Reproducir"])
    tocar("horario")
    buscar(app.switches["Orden aleatorio"].firstMatch)
    let aleatorio = app.switches["Orden aleatorio"].firstMatch
    aleatorio.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    let activado = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:aleatorio)
    XCTAssertEqual(XCTWaiter.wait(for:[activado],timeout:6),.completed)
    tocar("Guardar")
    buscar(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Aleatorio'")).firstMatch)
    tocar("muestra")
    let recorte = app.descendants(matching: .any)["recorte"].firstMatch
    buscar(recorte)
    for giro in ["lista-0", "lista-90"] {
      if giro == "lista-90" { tocar("Girar") }
      let listo = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "value == %@", giro), object: recorte)
      XCTAssertEqual(XCTWaiter.wait(for: [listo], timeout: 10), .completed)
    }
    tocar("Completa")
    capturar("Editor")
    tocar("subir")
    // Espera a que termine de cerrarse el editor. La cuadrícula vuelve a crear
    // las celdas al desplazarla, por lo que cada intento las consulta de nuevo.
    XCTAssertTrue(app.buttons["subir"].firstMatch.waitForNonExistence(timeout: 16))
    let pantalla = app.frame
    var tocada = false
    for _ in 0..<6 {
      let miniatura = app.buttons["foto-Foto"].firstMatch
      if miniatura.waitForExistence(timeout: 2), miniatura.exists {
        let rect = miniatura.frame
        let centro = CGPoint(x:rect.midX,y:rect.midY)
        if !rect.isEmpty, pantalla.insetBy(dx:0,dy:52).contains(centro),
            miniatura.exists, miniatura.isEnabled, miniatura.isHittable {
          app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:centro.x-pantalla.minX,dy:centro.y-pantalla.minY)).tap()
          tocada = true
          break
        }
      }
      app.swipeUp()
    }
    XCTAssertTrue(tocada, "La foto subida debe quedar accesible tras cerrar el editor")
    actual("Foto")
    capturar("Álbum")
    tocar("Anterior")
    actual("Jardín")
  }
}


extension Interfaz {
  @MainActor
  func probarNosotros(_ app: XCUIApplication) {
    guard app.launchArguments.contains("-MarcoEnsayo"),
          app.staticTexts["Álbum de prueba"].waitForExistence(timeout: 8)
    else { return XCTFail("Se requiere el álbum sintético del ensayo") }

    let teclado = app.keyboards.firstMatch
    func tocar(_ elemento: XCUIElement, _ id: String) -> Bool {
      // El gesto se inicia en el área libre. Nunca se desliza sobre las teclas.
      for intento in 0...5 {
        let pantalla = app.frame
        let limite = teclado.exists ? min(teclado.frame.minY, pantalla.maxY) : pantalla.maxY
        let alto = limite - pantalla.minY
        guard alto > 120 else { XCTFail("Sin espacio para tocar \(id)"); return false }
        let origen = app.coordinate(withNormalizedOffset: .zero)
        func punto(_ fraccion: CGFloat) -> XCUICoordinate {
          origen.withOffset(CGVector(dx: pantalla.width * 0.32, dy: alto * fraccion))
        }
        let existe = elemento.waitForExistence(timeout: intento == 0 ? 3 : 0.45)
        let marco = existe ? elemento.frame : CGRect.zero
        let centro = CGPoint(x: marco.midX, y: marco.midY)
        if existe && pantalla.contains(centro) && centro.y < limite - 4 &&
            elemento.isHittable && elemento.wait(for: \.isEnabled, toEqual: true, timeout: 5) {
          origen.withOffset(CGVector(dx: centro.x - pantalla.minX, dy: centro.y - pantalla.minY)).tap()
          return true
        }
        if intento == 5 { break }
        let arriba = existe && !marco.isEmpty && centro.y < pantalla.minY + alto / 2
        punto(arriba ? 0.30 : 0.78).press(forDuration: 0.08, thenDragTo: punto(arriba ? 0.78 : 0.30))
      }
      XCTFail("Control inaccesible en el ensayo: \(id)")
      return false
    }
    func boton(_ id: String) -> Bool { tocar(app.buttons[id].firstMatch, id) }

    let frase = app.staticTexts["frase-pareja"].firstMatch
    guard !frase.exists || frase.label != "Casa" else {
      return XCTFail("Reinicia el estado sintético antes de repetir el ensayo")
    }
    guard boton("nosotros") else { return }
    // Comprobar el botón sin abrir el carrete.
    let captura = XCTAttachment(screenshot: app.screenshot())
    captura.name = "Nosotros"
    captura.lifetime = .keepAlways
    add(captura)
    XCTAssertTrue(app.descendants(matching: .any)["elegir-portada"].firstMatch.waitForExistence(timeout: 6))
    let campo = app.descendants(matching: .any)["frase-propia"].firstMatch
    guard tocar(campo, "frase-propia") else { return }
    campo.typeText("Casa")
    let guardar = app.buttons["guardar-frase"].firstMatch
    XCTAssertTrue(guardar.wait(for: \.isEnabled, toEqual: true, timeout: 6))
    campo.typeText("\n")
    XCTAssertTrue(teclado.waitForNonExistence(timeout: 6))
    XCTAssertTrue(guardar.wait(for: \.isEnabled, toEqual: false, timeout: 6))
    guard boton("sello-Brote"), boton("cerrar-nosotros") else { return }
    let sello = app.descendants(matching: .any)["sello-actual"].firstMatch
    XCTAssertTrue(sello.waitForExistence(timeout: 10))
    XCTAssertTrue(sello.wait(for: \.label, toEqual: "Brote", timeout: 8))
    XCTAssertTrue(app.buttons["cerrar-nosotros"].firstMatch.waitForNonExistence(timeout: 6))
    XCTAssertTrue(frase.waitForExistence(timeout: 8))
    XCTAssertTrue(frase.wait(for: \.label, toEqual: "Casa", timeout: 8))
  }
}
