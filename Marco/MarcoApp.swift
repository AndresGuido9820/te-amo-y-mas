import Network
import PhotosUI
import SwiftUI

@main
struct MarcoApp: App {
  var body: some Scene { WindowGroup { MarcoView() } }
}

// El permiso solo se diagnostica si lo indica el sistema. Un fallo de
// descubrimiento puede tener otras causas, incluso con Wi-Fi disponible.
private enum RutaWiFi { case desconocida, disponible, noDisponible, sinPermiso }

private enum FalloMarco {
  case servidor, demora, interrupcion, respuesta, seguridad, llavero

  static func clasificar(_ error: Error) -> FalloMarco {
    if case Problema.aviso(let texto) = error, texto.hasPrefix("Desbloquea el iPhone") {
      return .llavero
    }
    guard let red = error as? URLError else { return .respuesta }
    switch red.code {
    case .timedOut: return .demora
    case .networkConnectionLost, .notConnectedToInternet, .dataNotAllowed: return .interrupcion
    case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
         .serverCertificateNotYetValid, .secureConnectionFailed, .clientCertificateRejected,
         .clientCertificateRequired: return .seguridad
    case .badServerResponse, .cannotParseResponse, .cannotDecodeContentData, .cannotDecodeRawData:
      return .respuesta
    default: return .servidor
    }
  }

  func detalle(_ ruta: RutaWiFi) -> String {
    if ruta == .sinPermiso {
      return "El permiso de red local está desactivado. Permite el acceso en Ajustes y vuelve a buscar el marco."
    }
    if ruta == .noDisponible {
      return "El Wi-Fi no está disponible. Conéctate al Wi-Fi de casa o a Marco-Local en Ajustes."
    }
    switch self {
    case .servidor:
      return "El marco no responde. Comprueba que esté encendido y conéctate al mismo Wi-Fi o a Marco-Local."
    case .demora:
      return "El marco está tardando en responder. Espera unos segundos y vuelve a buscarlo."
    case .interrupcion:
      return "Se interrumpió la conexión. Comprueba que sigas en el Wi-Fi de casa o en Marco-Local."
    case .respuesta:
      return "No se pudo actualizar el estado del marco. Vuelve a buscarlo en unos segundos."
    case .seguridad:
      return "No se pudo verificar la conexión segura con el marco. Revisa la red y vuelve a buscarlo."
    case .llavero:
      return "Desbloquea el iPhone para recuperar el vínculo y vuelve a buscar el marco."
    }
  }
}

@MainActor
final class Marco: ObservableObject {
  #if DEBUG
    static let ensayo = ProcessInfo.processInfo.arguments.contains("-MarcoEnsayo")
  #else
    static let ensayo = false
  #endif
  private(set) var api: Servicio
  private var rutas: [Servicio]
  private var monitor: NWPathMonitor?
  @Published private var wifi: RutaWiFi = .desconocida
  @Published private var fallo: FalloMarco = .servidor
  @Published private(set) var necesitaVinculo = false
  var indicacion: String {
    if sinRed { return fallo.detalle(wifi) }
    if album == nil {
      return necesitaVinculo ? "El vínculo ya no está activo. Solicita otra invitación en el iPhone principal."
        : "Escribe la invitación del teléfono principal."
    }
    return "Tu iPhone está conectado al marco por Wi-Fi."
  }
  init() {
    let opciones: [Servicio]
    if Self.ensayo {
      opciones = [Servicio(base: URL(string: "http://192.168.50.20:18089")!)]
    } else {
      opciones = [Servicio.nombre, Servicio.fija, Servicio.directa].map { Servicio(base: $0) }
    }
    rutas = opciones
    api = opciones[0]
    if !Self.ensayo {
      let red = NWPathMonitor(requiredInterfaceType: .wifi)
      red.pathUpdateHandler = { [weak self] ruta in
        let estado: RutaWiFi
        if ruta.status == .satisfied { estado = .disponible }
        else if ruta.unsatisfiedReason == .localNetworkDenied { estado = .sinPermiso }
        else if ruta.status == .unsatisfied { estado = .noDisponible }
        else { estado = .desconocida }
        Task { @MainActor [weak self] in self?.wifi = estado }
      }
      monitor = red
      red.start(queue: DispatchQueue(label: "marco.estado.wifi"))
    }
  }

  deinit { monitor?.cancel() }

  private func desconectar(_ error: Error) {
    let causa = FalloMarco.clasificar(error)
    if fallo != causa { fallo = causa }
    if comprobada { comprobada = false }
    if !sinRed { sinRed = true }
  }

  private func invalidarVinculo() {
    if album != nil { necesitaVinculo = true; album = nil }
    if comprobada { comprobada = false }
    if sinRed { sinRed = false }
  }

  func datos(_ item: PhotosPickerItem) async throws -> Data {
    #if DEBUG
      if Self.ensayo {
        guard let url = Bundle.main.url(forResource: "Muestra", withExtension: "jpg") else {
          throw Problema.foto
        }
        return try Data(contentsOf: url)
      }
    #endif
    do {
      guard let data = try await item.loadTransferable(type: Data.self) else { throw Problema.foto }
      return data
    } catch is CancellationError { throw CancellationError() }
    catch { throw Problema.foto }
  }
  @Published var album: Album?
  @Published var mensaje: String?
  @Published var enCurso: String?
  @Published var sinRed = false
  @Published var intento = 0
  @Published var iniciando = true
  private var turno = 0
  @Published private(set) var buscando = false
  @Published var conexionAbierta = false
  @Published var mostrandoMomentos = false
  @Published var mostrandoLugares = false
  @Published var comprobada = false
  private var lectura: Task<Void, Never>?
  var estado: String {
    if buscando { return "Buscando tu marco…" }
    if sinRed { return "Sin conexión" }
    return album == nil ? "Marco encontrado" : "Conectado"
  }

  func actualizar(buscar: Bool = false) async {
    guard enCurso == nil else { return }
    if lectura != nil {
      guard buscar && !buscando else { return }
      lectura?.cancel()
    }
    turno += 1
    let t = turno
    if buscar { comprobada = false }
    let recuperar = !api.tieneSesion && rutas.contains { $0.tieneSesion }
    let explorar = buscar || iniciando || sinRed || recuperar
    buscando = explorar
    let tarea = Task {
      defer {
        if t == turno {
          lectura = nil
          buscando = false
          iniciando = false
        }
      }
      do {
        #if DEBUG
          if Self.ensayo && ProcessInfo.processInfo.arguments.contains("-MarcoSinRed") {
            try await Task.sleep(for: .milliseconds(300))
            throw URLError(.notConnectedToInternet)
          }
        #endif
        if explorar {
          var opciones = rutas
          if recuperar { opciones.reverse() }
          #if DEBUG
            // En el ensayo, el botón debe superar una primera ruta sin servidor.
            if Self.ensayo && buscar {
              opciones.insert(Servicio(base: URL(string: "http://127.0.0.1:1")!), at: 0)
            }
          #endif
          let encontrada = try await Servicio.buscar(opciones)
          guard t == turno, !Task.isCancelled else { return }
          if encontrada !== api {
            api = encontrada
            rutas = [encontrada] + rutas.filter { $0 !== encontrada }
            intento += 1
          }
        }
        let a = try await api.estado()
        guard t == turno, !Task.isCancelled else { return }
        if necesitaVinculo { necesitaVinculo = false }
        if buscar { comprobada = true }
        if sinRed || buscar { intento += 1 }
        if sinRed { sinRed = false }
        if album?.revision != a.revision || album?.bajoVoltaje != a.bajoVoltaje { album = a }
      } catch Problema.sesion {
        if t == turno && !Task.isCancelled { invalidarVinculo() }
      } catch {
        guard t == turno, !Task.isCancelled, !(error is CancellationError) else { return }
        // El sondeo cambia el estado de la vista sin generar alertas repetidas.
        desconectar(error)
      }
    }
    lectura = tarea
    await tarea.value
  }

  @discardableResult
  func hacer(_ texto: String, trabajo: () async throws -> Void) async -> Bool {
    guard enCurso == nil else { return false }
    guard !sinRed, !buscando else {
      mensaje = sinRed ? indicacion : "Estamos buscando el marco. Espera a que se conecte y vuelve a intentarlo."
      return false
    }
    lectura?.cancel()
    lectura = nil
    turno += 1
    let vinculando = album == nil
    enCurso = texto
    defer { enCurso = nil }
    do {
      try await trabajo()
      sinRed = false
      necesitaVinculo = false
      return true
    } catch is CancellationError {
      return false
    } catch Problema.sesion {
      invalidarVinculo()
      mensaje = vinculando
        ? "No se pudo vincular este iPhone. Revisa las seis cifras o solicita una invitación nueva."
        : "El vínculo ya no está activo. Solicita una invitación en el iPhone principal."
    } catch Problema.foto {
      mensaje = "No se pudo leer la foto. Comprueba que esté descargada en Fotos y vuelve a elegirla."
    } catch {
      let resultado: String
      if vinculando {
        resultado = "No se pudo confirmar la vinculación."
      } else if texto == "Preparando…" || texto == "Añadiendo…" {
        resultado = "No se pudo confirmar el guardado. Revisa el álbum antes de volver a enviar las fotos."
      } else if texto == "Guardando…" {
        resultado = "No se pudo confirmar el horario. Revisa la programación antes de guardar de nuevo."
      } else {
        resultado = "No se pudo confirmar el cambio. Revisa el estado del marco antes de repetirlo."
      }
      if error is URLError {
        desconectar(error)
        mensaje = resultado + " " + indicacion
      } else if case Problema.aviso(let detalle) = error, detalle.hasPrefix("Desbloquea el iPhone") {
        mensaje = "Desbloquea el iPhone y vuelve a intentarlo."
      } else if vinculando {
        mensaje = "Revisa la invitación. Si venció, pide una nueva al iPhone principal."
      } else {
        mensaje = resultado
      }
    }
    return false
  }

  func accion(_ orden: String, _ campos: [String: Any] = [:]) {
    Task { await hacer("Actualizando…") { album = try await api.ordenar(orden, campos) } }
  }

  func guardar(_ fotos: [PhotosPickerItem], _ opciones: Ajustes) async -> Bool {
    await hacer("Preparando…") {
      for (i, foto) in fotos.enumerated() {
        enCurso = "Guardando \(i + 1) de \(fotos.count)…"
        let bytes = try await datos(foto)
        var config = opciones
        let nombre = opciones.nombre.trimmingCharacters(in: .whitespacesAndNewlines)
        config.nombre = nombre.isEmpty ? "Foto" : nombre
        if fotos.count > 1 { config.nombre += " \(i+1)" }
        let (estado, _) = try await api.guardar(bytes, config)
        album = estado
      }
    }
  }
}

extension View {
  @MainActor func errores(_ m: Marco) -> some View {
    alert(
      "Te amo y más", isPresented: Binding(get: { m.mensaje != nil }, set: { if !$0 { m.mensaje = nil } })
    ) {
      if m.sinRed {
        Button("Buscar mi marco") { Task { await m.actualizar(buscar: true) } }
      }
      Button("Comprendido", role: .cancel) {}
    } message: {
      Text(m.mensaje ?? "")
    }
  }
}

struct MarcoView: View {
  @StateObject private var m = Marco()
  @StateObject private var atlas = Atlas(ensayo: Marco.ensayo)
  @StateObject private var pareja = Pareja(ensayo: Marco.ensayo)
  @State private var editarPareja = false
  @Environment(\.scenePhase) private var fase
  private var sinConexion: some View {
    VStack(spacing: 0) {
      FirmaPareja(editar: $editarPareja)
      HStack(spacing:24) { EntradaMomentos(); EntradaLugares() }
      Conexion()
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color("Papel"))
  }
  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        if m.iniciando {
          ProgressView("Buscando tu marco…").frame(maxHeight: .infinity)
        } else if let album = m.album {
          Biblioteca(a: album).disabled(m.buscando || m.sinRed)
            .accessibilityHidden(m.sinRed)
            .overlay { if m.sinRed { sinConexion } }
        } else if m.sinRed {
          sinConexion
        } else {
          Vincular(editarPareja: $editarPareja).disabled(m.buscando)
        }
      }
      .background(Color("Papel").ignoresSafeArea())
      .safeAreaInset(edge: .top, spacing: 0) {
        if !m.sinRed && m.album?.bajoVoltaje == true {
          Label("El marco detectó bajo voltaje. Revisa el cable y el adaptador de corriente.",
                systemImage: "bolt.trianglebadge.exclamationmark")
            .font(.footnote).foregroundStyle(Color("Cacao"))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.14))
            .accessibilityIdentifier("aviso-voltaje")
        }
      }
      .navigationTitle("Te amo y más")
      .toolbar {
        if !m.iniciando && !m.sinRed {
          ToolbarItem(placement: .principal) {
            Button { m.comprobada = false; m.conexionAbierta = true } label: {
              HStack(spacing: 6) {
                Text("Te amo y más").font(.system(.headline, design: .serif)).foregroundStyle(Color("Cacao"))
                Image("Latido").renderingMode(.original).resizable().scaledToFit().frame(width: 26, height: 26)
              }
            }.accessibilityLabel("Conexión del marco").accessibilityIdentifier("conexion")
          }
        }
      }
      .sheet(isPresented: $m.conexionAbierta) {
        Conexion(detalle: true).presentationDetents(Marco.ensayo ? [.medium, .large] : [.large])
          .presentationDragIndicator(.visible)
      }
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
    }
    .sheet(isPresented: $m.mostrandoLugares) { Lugares().environmentObject(atlas) }
    .sheet(isPresented: $m.mostrandoMomentos) { Momentos().environmentObject(pareja).environmentObject(atlas) }
    .sheet(isPresented: $editarPareja) { Nosotros().environmentObject(pareja) }
    .environmentObject(pareja)
    .environmentObject(m)
    .environmentObject(atlas)
    .tint(Color(pareja.color))
    .errores(m)
    .task(id: fase == .active && m.album != nil && !m.sinRed) {
      guard fase == .active, m.album != nil, !m.sinRed, !Marco.ensayo else { return }
      while !Task.isCancelled {
        await atlas.sincronizar(m)
        do { try await Task.sleep(for:.seconds(30)) } catch {return}
      }
    }
    .task(id: fase) {
      guard fase == .active else { return }
      while !Task.isCancelled {
        await m.actualizar()
        if m.album != nil && !m.sinRed && !Marco.ensayo {
          await m.api.recordarRed()
          await pareja.sincronizar(m.api)
        }
        let proxima = (m.album?.nextAt ?? 0) - Int(Date().timeIntervalSince1970)
        let espera = m.sinRed ? 5 : (proxima > 0 ? min(proxima + 1, 10) : 10)
        do { try await Task.sleep(for: .seconds(espera)) } catch { return }
      }
    }
  }
}

struct Conexion: View {
  @EnvironmentObject var m: Marco
  @Environment(\.dismiss) private var cerrar
  var detalle = false
  @State private var verRed = false

  var body: some View {
    GeometryReader { geo in
      ScrollView {
        contenido.frame(maxWidth: 450, minHeight: geo.size.height).frame(maxWidth: .infinity)
      }
    }.background(Color("Papel").ignoresSafeArea())
  }

  private var contenido: some View {
    VStack(spacing: 14) {
      Spacer(minLength: 0)
      Image(m.sinRed ? "Abrazo" : "Latido").renderingMode(.original).resizable().scaledToFit()
        .frame(height: m.sinRed ? 80 : 54).accessibilityHidden(true)
      Text(m.estado).font(.title2.bold()).accessibilityIdentifier("estado-conexion")
      Text(m.indicacion)
        .foregroundStyle(.secondary).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("detalle-conexion")
      Button {
        Task { await m.actualizar(buscar: true) }
      } label: {
        HStack {
          if m.buscando { ProgressView().tint(.white) }
          Text(m.buscando ? "Buscando…" : "Buscar mi marco")
        }.frame(maxWidth: .infinity).padding(.vertical, 5)
      }.buttonStyle(.borderedProminent).controlSize(.large)
        .disabled(m.buscando || m.enCurso != nil).accessibilityIdentifier("buscar-marco")
      if !Marco.ensayo {
        if m.album != nil && !m.sinRed { AccesosMarco() }
        else if m.sinRed, let red = Servicio.redGuardada() {
          Button("Ver clave de Marco-Local") { verRed = true }
            .alert(red.ssid, isPresented:$verRed) { Button("Listo"){} } message: { Text(red.clave) }
        }
      }
      if detalle {
        if m.comprobada && !m.sinRed && m.album != nil {
          Label("Conexión comprobada", systemImage: "checkmark.circle")
            .font(.footnote).accessibilityIdentifier("comprobada")
        }
        Button("Listo") { cerrar() }.accessibilityIdentifier("cerrar-conexion")
      }
      #if os(iOS)
      if m.sinRed, let url = URL(string: UIApplication.openSettingsURLString) {
        Link("Revisar permiso de red local", destination: url).font(.subheadline)
          .accessibilityIdentifier("permiso-red-local")
      }
      #endif
      Spacer(minLength: 0)
    }.padding(.horizontal, 24).padding(.vertical, 18)
  }
}

struct Vincular: View {
  @Binding var editarPareja: Bool
  @EnvironmentObject var pareja: Pareja
  @EnvironmentObject var m: Marco
  @FocusState private var editandoCodigo: Bool
  @State private var codigo = ""

  var body: some View {
    ScrollView {
      if let datos = pareja.portada, let foto = imagen(datos) {
        GeometryReader { g in
          let ancho = g.size.width
          let alto = g.size.height
          HStack(spacing: 3) {
            foto.resizable().scaledToFill()
              .frame(width: pareja.otras.count == 2 ? (ancho - 3) * 0.64 : ancho, height: alto).clipped()
            if pareja.otras.count == 2 {
              VStack(spacing: 3) {
                ForEach(pareja.otras.indices, id: \.self) { i in
                  if let extra = imagen(pareja.otras[i]) {
                    extra.resizable().scaledToFill()
                      .frame(width: (ancho - 3) * 0.36, height: (alto - 3) / 2).clipped()
                  }
                }
              }
            }
          }
        }.frame(height: 220).accessibilityHidden(true)
      }
      FirmaPareja(editar: $editarPareja)
      HStack(spacing: 24) { EntradaMomentos(); EntradaLugares() }
      VStack(alignment: .leading, spacing: 16) {
        Text(m.necesitaVinculo ? "Vuelve a vincular tu iPhone" : "Marco encontrado").font(.title.bold())
        Text(
          "En el iPhone vinculado, toca el título de la app y luego «Invitar otro iPhone». Escribe aquí las seis cifras para compartir el álbum y los recuerdos."
        ).foregroundStyle(.secondary)
        SecureField("Código", text: $codigo).focused($editandoCodigo).accessibilityIdentifier("codigo")
          #if os(iOS)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
          #endif
          .multilineTextAlignment(.center).font(.title2.monospacedDigit())
          .padding().background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
          .onChange(of: codigo) { _, v in
            codigo = String(v.filter { $0.isASCII && $0.isNumber }.prefix(6))
            if codigo.count == 6 { editandoCodigo = false }
          }
        Text("Tu vínculo se guarda en el llavero de este iPhone.").font(.footnote).foregroundStyle(.secondary)
        Button {
          let c = codigo
          codigo = ""
          Task {
            await m.hacer("Vinculando…") {
              m.album = try await m.api.vincular(c)
            }
          }
        } label: {
          Text(m.enCurso ?? "Vincular").frame(maxWidth: .infinity).padding(.vertical, 6)
        }.buttonStyle(.borderedProminent).controlSize(.large)
          .disabled(codigo.count != 6 || m.enCurso != nil).accessibilityIdentifier("vincular")
      }.padding(24)
    }
  }
}

func imagen(_ bytes: Data) -> Image? {
  #if os(iOS)
    guard let img = UIImage(data: bytes) else { return nil }
    return Image(uiImage: img)
  #else
    guard let img = NSImage(data: bytes) else { return nil }
    return Image(nsImage: img)
  #endif
}

struct Remota: View {
  @EnvironmentObject var m: Marco
  let foto: Foto
  let tipo: Variante
  @State private var imagenActual: Image?
  @State private var fallo = false
  @State private var reintento = 0
  var body: some View {
    Color.secondary.opacity(0.07).overlay {
      if let imagenActual {
        imagenActual.resizable().interpolation(tipo == .ink ? .none : .high).scaledToFill().allowsHitTesting(false)
      } else if fallo {
        Button("Recargar", systemImage: "arrow.clockwise") { reintento += 1 }.labelStyle(.iconOnly)
      } else {
        ProgressView()
      }
    }.clipped().contentShape(Rectangle()).accessibilityLabel(foto.name).accessibilityValue(
      fallo ? "No se pudo cargar. Toca Recargar." : (imagenActual == nil ? "pendiente" : tipo.rawValue)
    )
    .task(id: "\(foto.id)-\(tipo.rawValue)-\(m.intento)-\(reintento)") {
      imagenActual = nil
      fallo = false
      do {
        let data = try await m.api.imagen(foto.id, tipo)
        try Task.checkCancellation()
        imagenActual = imagen(data)
        fallo = imagenActual == nil
      } catch { if !Task.isCancelled { fallo = true } }
    }
  }
}

private struct AccesosMarco: View {
  @EnvironmentObject var m: Marco
  @EnvironmentObject var pareja: Pareja
  @Environment(\.scenePhase) private var fase
  @State private var acceso: Servicio.Vinculos?
  @State private var codigo: String?
  @State private var clave: String?
  @State private var aviso: String?
  @State private var eliminar = false
  @State private var trabajando = false
  @State private var vence: Date?
  var body: some View {
    VStack(spacing: 14) {
      Divider()
      Label(m.api.base == Servicio.directa ? "Marco-Local" : "Wi-Fi de casa", systemImage:"wifi")
        .font(.headline)
      Text(pareja.estado).font(.footnote).foregroundStyle(.secondary)
      Button(clave == nil ? "Ver clave de Marco-Local" : "Ocultar clave") {
        if clave != nil { clave = nil }
        else { operar { clave = try await m.api.red().clave } }
      }.accessibilityIdentifier("mostrar-red")
      if let clave {
        Text(clave).font(.system(.body,design:.monospaced)).privacySensitive().textSelection(.enabled)
        Text("En Ajustes → Wi-Fi, elige Marco-Local. Puedes seguir conectado aunque indique que no hay internet.").font(.footnote).foregroundStyle(.secondary)
      }
      if let acceso {
        if acceso.total == 1 && acceso.principal {
          if let codigo {
            Text(codigo).font(.largeTitle.bold().monospacedDigit()).privacySensitive()
            Text("Para el segundo iPhone. Sirve una vez y vence en 5 minutos.").font(.footnote)
          }
          Button(codigo == nil ? "Invitar otro iPhone" : "Generar otra invitación") {
            operar {
              codigo = try await m.api.invitar()
              vence = Date().addingTimeInterval(300)
            }
          }.buttonStyle(.bordered).accessibilityIdentifier("invitar")
          Text("Al aceptar, ambos podrán ver y editar las fotos, los recuerdos y el carrusel.").font(.footnote).foregroundStyle(.secondary)
        } else if acceso.total == 2 {
          Label("Nuestro álbum · 2 iPhones",systemImage:"person.2.fill").font(.subheadline)
          if acceso.principal {
            Button("Desvincular el segundo iPhone",role:.destructive) { eliminar = true }
          }
        }
      }
      if let aviso { Text(aviso).font(.footnote).foregroundStyle(.red) }
    }.multilineTextAlignment(.center).disabled(trabajando)
    .confirmationDialog("¿Desvincular el otro iPhone?",isPresented:$eliminar) {
      Button("Desvincular",role:.destructive) { operar {
        try await m.api.desvincular()
        acceso = try await m.api.vinculos()
      } }
    } message: { Text("Perderá acceso al marco. Las fotos que ya descargó seguirán en ese iPhone.") }
    .onChange(of:fase) { _, nueva in if nueva != .active { codigo = nil; clave = nil } }
    .task(id:fase) {
      while fase == .active && !Task.isCancelled {
        if let estado = try? await m.api.vinculos() {
          acceso = estado
          if estado.total == 2 || (vence ?? .distantFuture) <= Date() { codigo = nil }
        }
        do { try await Task.sleep(for:.seconds(4)) } catch { return }
      }
    }
  }
  private func operar(_ trabajo:@escaping @MainActor () async throws -> Void) {
    trabajando = true
    aviso = nil
    Task { @MainActor in
      defer { trabajando = false }
      do { try await trabajo() }
      catch is CancellationError { return }
      catch Problema.sesion { aviso = "El vínculo ya no está activo. Vuelve a vincular este iPhone." }
      catch {
        if error is URLError {
          aviso = "No se pudo confirmar la operación. " + FalloMarco.clasificar(error).detalle(.desconocida)
        } else {
          aviso = "No se pudo confirmar la operación. Comprueba la conexión antes de repetirla."
        }
      }
    }
  }
}
