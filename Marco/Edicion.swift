import ImageIO
import PhotosUI
import SwiftUI

// Preferencias de este teléfono. El ensayo no lee ni escribe el almacén real.
struct PreferenciasLocales {
  @MainActor static let actual = PreferenciasLocales(ensayo: Marco.ensayo)
  private let almacen: UserDefaults?

  init(ensayo: Bool, almacen: UserDefaults = .standard) {
    self.almacen = ensayo ? nil : almacen
  }

  var ajustes: Ajustes {
    var nuevos = Ajustes()
    if let tono = almacen?.string(forKey: "marco.editor.tono"),
       ["color", "mono", "paper", "bold"].contains(tono) { nuevos.tono = tono }
    if let modo = almacen?.string(forKey: "marco.editor.encuadre"),
       ["cover", "contain"].contains(modo) { nuevos.encuadre = modo }
    return nuevos
  }

  func guardar(_ opciones: Ajustes) {
    almacen?.set(opciones.tono, forKey: "marco.editor.tono")
    almacen?.set(opciones.encuadre, forKey: "marco.editor.encuadre")
  }

  var tinta: Bool {
    get { almacen?.bool(forKey: "marco.vista.tinta") ?? false }
    nonmutating set { almacen?.set(newValue, forKey: "marco.vista.tinta") }
  }
  var favoritas: Bool {
    get { almacen?.bool(forKey: "marco.vista.favoritas") ?? false }
    nonmutating set { almacen?.set(newValue, forKey: "marco.vista.favoritas") }
  }
}

struct Editor: View {
  let fotos: [PhotosPickerItem]
  @EnvironmentObject var m: Marco
  @Environment(\.dismiss) private var salir
  @State private var opciones = PreferenciasLocales.actual.ajustes
  @State private var vista: Image?
  @State private var proporcion = 1.0
  @State private var errorCarga: String?
  @State private var errorGuardado: String?
  @State private var buscando = false
  @State private var intento = 0
  @State private var indice = 0
  @State private var origen: CGPoint?
  private var vertical: Bool { opciones.giro % 180 != 0 }
  var body: some View {
    NavigationStack {
      if Marco.ensayo { formulario.errores(m) } else { formulario }
    }.task(id: [indice, intento]) {
      guard fotos.indices.contains(indice) else { return }
      vista = nil
      errorCarga = nil
      let original: Data
      do {
        original = try await m.datos(fotos[indice])
        try Task.checkCancellation()
      } catch {
        guard !Task.isCancelled else { return }
        errorCarga = "No pude abrir la foto. Si está en iCloud, ábrela en Fotos con internet y espera a que se descargue. Después vuelve aquí."
        return
      }
      do {
        let mini = try await Task.detached(priority: .userInitiated) {
          try Servicio.preparar(original, limite: 960)
        }.value
        try Task.checkCancellation()
        guard let ref = CGImageSourceCreateWithData(mini as CFData, nil),
          let img = CGImageSourceCreateImageAtIndex(ref, 0, nil)
        else { throw Problema.foto }
        proporcion = Double(img.width) / Double(img.height)
        vista = imagen(mini)
      } catch {
        guard !Task.isCancelled else { return }
        errorCarga = "No pude preparar la vista previa. Si vuelve a fallar, cancela y elige otra foto o una copia en JPEG."
      }
    }
  }

  private var formulario: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        recorte.aspectRatio(5.0 / 3, contentMode: .fit)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Vista previa de la selección")
          .accessibilityIdentifier("recorte")
          .accessibilityValue(vista == nil ? "pendiente" : "lista-\(opciones.giro)")
        VStack(alignment: .leading, spacing: 16) {
          if let errorCarga, !Marco.ensayo {
            aviso(errorCarga)
            Button("Reintentar carga", systemImage: "arrow.clockwise") { intento += 1 }
              .buttonStyle(.bordered)
          }
          HStack {
            if fotos.count > 1 {
              Button("Anterior", systemImage: "chevron.left") { indice -= 1 }.disabled(
                indice == 0
              ).labelStyle(.iconOnly)
              Text("\(indice+1) de \(fotos.count)").monospacedDigit()
              Button("Siguiente", systemImage: "chevron.right") { indice += 1 }.disabled(
                indice + 1 >= fotos.count
              ).labelStyle(.iconOnly)
            } else {
              Text("Encuadre").font(.headline)
            }
            Spacer()
            Button("Girar", systemImage: "rotate.right") {
              opciones.giro = (opciones.giro + 90) % 360
              opciones.x = 0.5
              opciones.y = 0.5
            }
          }
          Picker("Encuadre", selection: $opciones.encuadre) {
            Text("Llenar").tag("cover")
            Text("Completa").tag("contain")
          }.pickerStyle(.segmented)
          Picker("Tratamiento", selection: $opciones.tono) {
            Text("Color").tag("color")
            Text("B/N").tag("mono")
            Text("Tricolor").tag("paper")
            Text("Intenso").tag("bold")
          }.pickerStyle(.segmented)
          Text(
            "Arrastra para encuadrar. El color de esta vista es el original. Al guardar, elige «Ver tinta» para comprobar la trama del panel."
          )
          .font(.subheadline).foregroundStyle(.secondary)
          if fotos.count > 1 {
            Text("Se aplicarán los mismos ajustes al grupo.").font(.subheadline)
          }
          TextField(
            fotos.count > 1 ? "Nombre del grupo" : "Nombre de la foto", text: $opciones.nombre
          )
          .textFieldStyle(.roundedBorder).controlSize(.large)
          if let errorGuardado { aviso(errorGuardado) }
          guardar
        }.padding(.horizontal)
      }.padding(.bottom, 25)
    }
    .navigationTitle("Añadir fotos")
    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { salir() } } }
    .disabled(m.enCurso != nil || buscando)
    .interactiveDismissDisabled(m.enCurso != nil || buscando)
  }

  private func aviso(_ texto: String) -> some View {
    Label(texto, systemImage: "exclamationmark.triangle")
      .font(.subheadline).fixedSize(horizontal: false, vertical: true)
      .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var guardar: some View {
    if !Marco.ensayo && m.sinRed {
      Button {
        buscando = true
        Task {
          defer { buscando = false }
          await m.actualizar(buscar: true)
          errorGuardado = m.sinRed ? m.indicacion : nil
        }
      } label: {
        Text(buscando ? "Buscando…" : "Buscar mi marco").frame(maxWidth: .infinity)
      }.controlSize(.large).buttonStyle(.borderedProminent)
    } else {
      Button {
        let seleccion = opciones
        Task {
          if await m.guardar(fotos, seleccion) {
            PreferenciasLocales.actual.guardar(seleccion)
            salir()
          } else if !Marco.ensayo {
            // La hoja sigue abierta. Evitar una segunda alerta detrás del editor.
            errorGuardado = m.mensaje ?? "No pude confirmar el guardado. Revisa la conexión con el marco y vuelve a intentarlo."
            m.mensaje = nil
          }
        }
      } label: {
        Text(m.enCurso ?? (errorGuardado == nil ? "Guardar en el álbum" : "Reintentar guardado"))
          .frame(maxWidth: .infinity)
      }.controlSize(.large).buttonStyle(.borderedProminent).disabled(errorCarga != nil || vista == nil)
        .accessibilityIdentifier("subir")
    }
  }

  private var recorte: some View {
    GeometryReader { g in
      let area = g.size
      let ratio = vertical ? 1 / proporcion : proporcion
      let ancho =
        opciones.encuadre == "contain"
        ? min(area.width, area.height * ratio) : max(area.width, area.height * ratio)
      let alto = ancho / ratio
      let dx = area.width - ancho
      let dy = area.height - alto
      ZStack {
        Color.white
        if let vista {
          vista.resizable().frame(width: vertical ? alto : ancho, height: vertical ? ancho : alto)
            .rotationEffect(.degrees(Double(opciones.giro)))
            .position(x: ancho / 2 + dx * opciones.x, y: alto / 2 + dy * opciones.y)
        } else if errorCarga != nil {
          Text("Foto no disponible").foregroundStyle(.black)
        } else {
          ProgressView().tint(.gray)
        }
      }.frame(width: area.width, height: area.height).clipped().contentShape(Rectangle())
        .gesture(
          DragGesture().onChanged { v in
            let base = origen ?? CGPoint(x: opciones.x, y: opciones.y)
            origen = base
            if abs(dx) > 1 { opciones.x = min(1, max(0, base.x + v.translation.width / dx)) }
            if abs(dy) > 1 { opciones.y = min(1, max(0, base.y + v.translation.height / dy)) }
          }.onEnded { _ in origen = nil })
    }
  }
}

func duracion(_ segundos: Int) -> String {
  if segundos % 86400 == 0 { return segundos == 86400 ? "1 día" : "\(segundos/86400) días" }
  if segundos % 3600 == 0 { return "\(segundos/3600) h" }
  if segundos % 60 == 0 { return "\(segundos/60) min" }
  return "\(segundos) s"
}

struct Horario: View {
  @EnvironmentObject var m: Marco
  @Environment(\.dismiss) private var salir
  @State private var intervalo: Int
  @State private var aleatorio: Bool
  @State private var descanso: Bool
  @State private var inicio: Date
  @State private var fin: Date
  private let simulacion: Bool
  private static let formato: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "America/Bogota")
    f.dateFormat = "HH:mm"
    return f
  }()
  init(a: Album) {
    simulacion = a.simulation
    _intervalo = State(initialValue: a.interval)
    _aleatorio = State(initialValue: a.shuffle)
    _descanso = State(initialValue: !a.quietStart.isEmpty)
    _inicio = State(
      initialValue: Self.formato.date(from: a.quietStart.isEmpty ? "22:00" : a.quietStart) ?? Date()
    )
    _fin = State(
      initialValue: Self.formato.date(from: a.quietEnd.isEmpty ? "07:00" : a.quietEnd) ?? Date())
  }
  private var horas: [String] {
    descanso ? [inicio, fin].map(Self.formato.string(from:)) : ["", ""]
  }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("Cambiar cada", selection: $intervalo) {
            ForEach(
              Array(Set([10, 60, 180, 300, 900, 1800, 3600, 21600, 86400, 604800, intervalo]))
                .sorted().filter { simulacion || $0 >= 180 }, id: \.self
            ) {
              Text(duracion($0)).tag($0)
            }
          }
          Toggle("Orden aleatorio", isOn: $aleatorio)
        } footer: {
          Text(
            simulacion
              ? "Los cambios se ven en la app. La pantalla física sigue en reposo."
              : "El panel descansa al menos tres minutos entre cambios.")
        }
        Section {
          Toggle("Descanso nocturno", isOn: $descanso)
          if descanso {
            DatePicker("Desde", selection: $inicio, displayedComponents: .hourAndMinute)
            DatePicker("Hasta", selection: $fin, displayedComponents: .hourAndMinute)
          }
        } footer: {
          Text(
            descanso && horas[0] == horas[1]
              ? "Elige dos horas distintas." : "El horario usa la hora de Colombia.")
        }
      }.environment(\.timeZone, Self.formato.timeZone)
        .navigationTitle("Carrusel")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { salir() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Guardar") {
              Task {
                let ok = await m.hacer("Guardando…") {
                  m.album = try await m.api.ordenar(
                    "settings",
                    [
                      "interval": intervalo, "shuffle": aleatorio, "quietStart": horas[0],
                      "quietEnd": horas[1],
                    ])
                }
                if ok { salir() }
              }
            }.disabled((descanso && horas[0] == horas[1]) || m.enCurso != nil)
          }
        }.errores(m)
    }
  }
}

struct Orden: View {
  @EnvironmentObject var m: Marco
  @Environment(\.dismiss) private var salir
  var body: some View {
    NavigationStack {
      let lista = m.album?.photos ?? []
      List {
        ForEach(lista) { p in
          HStack {
            Remota(foto: p, tipo: .thumb).frame(width: 70, height: 42).clipShape(
              RoundedRectangle(cornerRadius: 5))
            Text(p.name).lineLimit(1)
          }
        }.onMove { indices, destino in
          var ids = lista.map(\.id)
          ids.move(fromOffsets: indices, toOffset: destino)
          m.accion("order", ["ids": ids])
        }
      }
      #if os(iOS)
        .environment(\.editMode, .constant(.active))
      #endif
      .disabled(m.enCurso != nil)
      .navigationTitle("Orden del álbum")
      .toolbar { Button("Listo") { salir() } }.errores(m)
    }
  }
}
