import Foundation
import MapKit
import SwiftUI

struct Lugares: View {
  @EnvironmentObject var marco: Marco
  @EnvironmentObject var atlas: Atlas
  @Environment(\.dismiss) private var cerrar
  @State private var camino: [String] = []
  @State private var planoLocal = false
  @State private var vistaInicial = true
  @State private var verIsla = false

  private var puntos: [PuntoAlbum] {
    atlas.sitios.enumerated().compactMap { PuntoAlbum($0.element, numero: $0.offset + 1) }
  }

  var body: some View {
    NavigationStack(path: $camino) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if !atlas.sitios.isEmpty {
            RutaDeDos(sitios:atlas.sitios.count, fotos:atlas.sitios.reduce(0){$0+$1.fotos.count})
              .padding(.vertical,6)
          }
          if let mensaje = atlas.mensaje {
            AvisoDeDos(titulo:marco.sinRed ? "Sin conexión" : "Descarga pendiente",detalle:mensaje,accion:atlas.recuperando ? "Buscando…" : "Reintentar") { Task { await atlas.reintentar() } }
              .disabled(atlas.recuperando)
              .padding(.vertical,8).accessibilityIdentifier("estado-lugares")
          }
          if atlas.descargando {
            ProgressView(value:Double(atlas.avance),total:Double(max(1,atlas.pendientes))) {
              Text("Guardando fotos y miniaturas · \(atlas.avance) de \(atlas.pendientes)").font(.caption)
            }.padding(.vertical,8)
          }
          if !puntos.isEmpty {
            if puntos.contains(where: { $0.id == "isla" }) && puntos.count > 1 {
              HStack(spacing: 20) {
                ForEach([false,true],id: \.self) { isla in
                  Button {
                    verIsla = isla
                  } label: {
                    Text(isla ? "La isla" : "Otros lugares")
                      .font(.subheadline.weight(verIsla == isla ? .bold : .regular))
                      .foregroundStyle(verIsla == isla ? Color("Bosque") : Color.secondary)
                      .frame(minHeight:44)
                      .overlay(alignment:.bottom) { if verIsla == isla { Capsule().fill(Color("Bosque")).frame(height:2) } }
                  }.buttonStyle(.plain).accessibilityAddTraits(verIsla == isla ? .isSelected : [])
                }
                Spacer()
              }
              mapa(puntos.filter{ ($0.id == "isla") == verIsla })
            } else {
              mapa(puntos)
            }
          }
          if !atlas.sitios.isEmpty {
            HStack {
              Text("Álbumes").font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(Color("Cacao"))
              Spacer()
              if atlas.descargando { ProgressView().controlSize(.small) }

            }.padding(.top, 17).padding(.bottom, 6)
            ForEach(Array(atlas.sitios.enumerated()), id: \.element.id) { i, sitio in
              Button { camino = [sitio.id] } label: {
                FilaLugar(sitio: sitio, numero: i + 1)
              }.buttonStyle(.plain).accessibilityIdentifier("sitio-" + sitio.id)
              if i + 1 < atlas.sitios.count { Divider().padding(.leading, 90) }
            }
          } else if atlas.descargando {
            ProgressView("Preparando los álbumes…")
              .frame(maxWidth: .infinity).padding(.vertical, 70)
          } else {
            ContentUnavailableView(
              "Sin álbumes todavía", systemImage: "photo.on.rectangle.angled",
              description: Text("Cuando el marco esté disponible, aquí aparecerán los lugares y sus fotos."))
          }

        }.padding(.horizontal, 16).padding(.bottom, 24)
      }
      .background(Color("Papel").ignoresSafeArea())
      .navigationTitle("Nuestros lugares")
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Listo") { cerrar() }.accessibilityIdentifier("cerrar-lugares")
        }
      }
      .navigationDestination(for: String.self) { id in
        AlbumLugar(id: id) { camino.removeAll() }
      }
    }
    .onAppear { atlas.conectar(marco); if vistaInicial { planoLocal=atlas.directa || atlas.sinRed; vistaInicial=false } }
    .tint(Color("Bosque"))
  }

  private func mapa(_ lugares: [PuntoAlbum]) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Picker("Vista del mapa", selection: $planoLocal) {
        Text("Mapa").tag(false)
        Text("Plano sin internet").tag(true)
      }.pickerStyle(.segmented).accessibilityIdentifier("modo-mapa").padding(.top, 6)
      Group {
        if planoLocal {
          PlanoLugares(puntos: lugares) { camino = [$0] }
        } else {
          Map(initialPosition: .region(PuntoAlbum.region(lugares)),
              interactionModes: [.pan, .zoom]) {
            ForEach(lugares) { punto in
              Annotation(punto.sitio.nombre, coordinate: punto.coordenada, anchor: .bottom) {
                Button { camino = [punto.id] } label: {
                  PinLugar(punto: punto)
                }.buttonStyle(.plain)
                  .accessibilityLabel(punto.etiqueta)
                  .accessibilityIdentifier("pin-lugar-" + punto.id)
              }.annotationTitles(.hidden)
            }
          }
          .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
          .id(lugares.map { $0.id })
        }
      }
      .frame(maxWidth: .infinity).frame(height: 250)
      .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
      .accessibilityElement(children: .contain).accessibilityIdentifier("mapa-lugares")
      Label(planoLocal ? "Los números corresponden a los álbumes. Posiciones aproximadas."
                       : "Ubicaciones aproximadas. Toca una foto para abrir su álbum.",
            systemImage: "mappin.and.ellipse")
        .foregroundStyle(.secondary).font(.footnote).fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct PuntoAlbum: Identifiable {
  let sitio: Sitio
  let numero: Int
  let coordenada: CLLocationCoordinate2D
  var id: String { sitio.id }
  var etiqueta: String { sitio.nombre + ", " + textoCantidad(sitio.fotos.count) }

  init?(_ sitio: Sitio, numero: Int) {
    guard let lat = sitio.lat, let lon = sitio.lon else { return nil }
    let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    guard CLLocationCoordinate2DIsValid(coord) else { return nil }
    self.sitio = sitio
    self.numero = numero
    self.coordenada = coord
  }

  static func region(_ puntos: [PuntoAlbum]) -> MKCoordinateRegion {
    let lat = puntos.map { $0.coordenada.latitude }
    let lon = puntos.map { $0.coordenada.longitude }
    let norte = lat.max() ?? 0, sur = lat.min() ?? 0
    let oeste = lon.min() ?? 0, este = lon.max() ?? 0
    let alto = min(170.0, max(0.05, (norte - sur) * 1.95))
    let ancho = min(359.0, max(0.05, (este - oeste) * 1.42))
    // Reserva aire sobre la posición para que se vea completa la miniatura.
    return MKCoordinateRegion(
      center: CLLocationCoordinate2D(
        latitude: max(-85.0, min(85.0, (norte + sur) / 2 + alto * 0.11)),
        longitude: (oeste + este) / 2),
      span: MKCoordinateSpan(latitudeDelta: alto, longitudeDelta: ancho))
  }
}

private func textoCantidad(_ n: Int) -> String { n == 1 ? "1 foto" : "\(n) fotos" }

private struct MiniLugar: View {
  @EnvironmentObject var atlas: Atlas
  let foto: FotoLugar?
  var body: some View {
    Rectangle().fill(Color("Bosque").opacity(0.09))
      .overlay {
        if let foto, let img = atlas.imagen(foto, mini: true) {
          img.resizable().scaledToFill()
        } else {
          Image(systemName: "photo").foregroundStyle(Color("Bosque").opacity(0.7))
        }
      }.clipped().accessibilityHidden(true)
  }
}

private struct PinLugar: View {
  let punto: PuntoAlbum
  var body: some View {
    VStack(spacing: -4) {
      MiniLugar(foto: punto.sitio.fotos.first)
        .frame(width: 45, height: 43)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .padding(3).background(.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .topTrailing) {
          Text("\(punto.sitio.fotos.count)").font(.caption2.weight(.bold)).monospacedDigit()
            .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20)
            .background(Color("Bosque"), in: Capsule()).foregroundStyle(.white)
            .overlay(Capsule().stroke(.white, lineWidth: 1.5)).offset(x: 6, y: -6)
        }
      Image(systemName: "arrowtriangle.down.fill").font(.caption).foregroundStyle(.white)
    }.shadow(color: .black.opacity(0.25), radius: 3, y: 2).contentShape(Rectangle())
  }
}

// Sin teselas, geocodificación ni permisos de ubicación. Los puntos que coinciden
// se separan en la cuadrícula más próxima, con una guía a su posición original.
private struct PlanoLugares: View {
  let puntos: [PuntoAlbum]
  let abrir: (String) -> Void
  private struct Posicion: Identifiable {
    let punto: PuntoAlbum
    let real, centro: CGPoint
    var id: String { punto.id }
  }

  private func posiciones(_ tam: CGSize) -> [Posicion] {
    let region = PuntoAlbum.region(puntos)
    let w = max(1, tam.width - 54), h = max(1, tam.height - 54)
    let columnas = max(1, Int(w / 45) + 1), filas = max(1, Int(h / 45) + 1)
    var celdas: [CGPoint] = []
    for fila in 0..<filas {
      for columna in 0..<columnas {
        celdas.append(CGPoint(x: 27 + w * CGFloat(columna) / CGFloat(max(1, columnas - 1)),
                               y: 27 + h * CGFloat(fila) / CGFloat(max(1, filas - 1))))
      }
    }
    return puntos.map { punto in
      let dx = (punto.coordenada.longitude - region.center.longitude) / region.span.longitudeDelta
      let dy = (region.center.latitude - punto.coordenada.latitude) / region.span.latitudeDelta
      let real = CGPoint(x: 27 + w * (0.5 + dx), y: 27 + h * (0.39 + dy))
      func distancia(_ i: Int) -> CGFloat { hypot(celdas[i].x - real.x, celdas[i].y - real.y) }
      let i = celdas.indices.min { distancia($0) < distancia($1) }
      return Posicion(punto: punto, real: real, centro: i.map { celdas.remove(at: $0) } ?? real)
    }
  }

  var body: some View {
    GeometryReader { geo in
      let sitios = posiciones(geo.size)
      ZStack(alignment: .topLeading) {
        Color("Bosque").opacity(0.075)
        Canvas { contexto, tam in
          var cuadricula = Path()
          for x in stride(from: 0.0, through: tam.width, by: 23) {
            cuadricula.move(to: CGPoint(x: x, y: 0))
            cuadricula.addLine(to: CGPoint(x: x, y: tam.height))
          }
          for y in stride(from: 0.0, through: tam.height, by: 23) {
            cuadricula.move(to: CGPoint(x: 0, y: y))
            cuadricula.addLine(to: CGPoint(x: tam.width, y: y))
          }
          contexto.stroke(cuadricula, with: .color(Color("Bosque").opacity(0.12)), lineWidth: 0.65)
          for s in sitios {
            var guia = Path()
            guia.move(to: s.real)
            guia.addLine(to: s.centro)
            contexto.stroke(guia, with: .color(Color("Bosque")), lineWidth: 1.3)
            let punto = CGRect(x: s.real.x - 2, y: s.real.y - 2, width: 4, height: 4)
            contexto.fill(Path(ellipseIn: punto), with: .color(Color("Bosque")))
          }
        }
        ForEach(sitios) { s in
          Button { abrir(s.id) } label: {
            Text("\(s.punto.numero)").font(.subheadline.bold()).monospacedDigit()
              .frame(width: 34, height: 34).foregroundStyle(.white)
              .background(Color("Bosque"), in: Circle())
              .overlay(Circle().stroke(Color("Papel"), lineWidth: 2))
              .frame(width: 44, height: 44).contentShape(Circle())
          }.buttonStyle(.plain).position(s.centro)
            .accessibilityLabel(s.punto.etiqueta)
            .accessibilityIdentifier("pin-lugar-" + s.id)
        }
      }
    }
  }
}

private struct FilaLugar: View {
  let sitio: Sitio
  let numero: Int
  var body: some View {
    HStack(spacing: 15) {
      MiniLugar(foto: sitio.fotos.first).frame(width: 75, height: 63)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(alignment: .bottomLeading) {
          Text("\(numero)").font(.caption2.bold()).monospacedDigit()
            .foregroundStyle(.white).frame(width: 21, height: 21)
            .background(Color("Bosque"), in: Circle())
            .overlay(Circle().stroke(Color("Papel"), lineWidth: 1.5)).offset(x: 4, y: -4)
        }
      VStack(alignment: .leading, spacing: 4) {
        Text(sitio.nombre).font(.headline).foregroundStyle(Color("Cacao"))
          .multilineTextAlignment(.leading)
        Text(textoCantidad(sitio.fotos.count)).font(.subheadline).foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
    }.padding(.vertical, 10).contentShape(Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(sitio.nombre + ", " + textoCantidad(sitio.fotos.count))
  }
}

private struct AlbumLugar: View {
  @EnvironmentObject var atlas: Atlas
  let id: String
  let volver: () -> Void
  @State private var abierta: FotoLugar?
  private var sitio: Sitio? { atlas.sitios.first { $0.id == id } }

  var body: some View {
    ScrollView {
      if let sitio, !sitio.fotos.isEmpty {
        HStack {
          Text(textoCantidad(sitio.fotos.count)).font(.subheadline).foregroundStyle(.secondary)
          Spacer()
          if atlas.descargando { ProgressView().controlSize(.small) }
        }.padding(.horizontal).padding(.vertical, 10)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 3)], spacing: 3) {
          ForEach(sitio.fotos) { foto in
            Button { abierta = foto } label: {
              MiniLugar(foto: foto).aspectRatio(1, contentMode: .fit).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("foto-lugar-" + foto.id)
              .accessibilityLabel("Ver foto " + fechaLugar(foto.fecha))
          }
        }.padding(.horizontal, 3)
      } else {
        ContentUnavailableView("Sin fotos disponibles", systemImage: "photo.stack")
      }
    }
    .background(Color("Papel").ignoresSafeArea())
    .navigationTitle(sitio?.nombre ?? "Álbum")
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden()
      .fullScreenCover(item: $abierta) { foto in detalle(foto) }
    #else
      .sheet(item: $abierta) { foto in detalle(foto).frame(minWidth: 580, minHeight: 440) }
    #endif
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button(action: volver) { Label("Lugares", systemImage: "chevron.left") }
          .accessibilityIdentifier("volver-sitios")
      }
    }
  }

  private func detalle(_ foto: FotoLugar) -> some View {
    let fotos = sitio?.fotos ?? []
    return VisorLugar(fotos: fotos.isEmpty ? [foto] : fotos, seleccion: foto, sitio: sitio)
      .environmentObject(atlas)
  }
}

private func fechaLugar(_ fecha: String) -> String {
  let partes = fecha.split(separator: "-").compactMap { Int($0) }
  guard partes.count == 3, (1...12).contains(partes[1]), (1...31).contains(partes[2]) else {
    return "Sin fecha"
  }
  let meses = ["enero", "febrero", "marzo", "abril", "mayo", "junio",
               "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
  return "\(partes[2]) de \(meses[partes[1]-1]) de \(partes[0])"
}

private struct VisorLugar: View {
  @EnvironmentObject var atlas: Atlas
  @Environment(\.dismiss) private var cerrar
  let fotos: [FotoLugar]
  let sitio: Sitio?
  private var nombre: String { sitio?.nombre ?? "" }
  @State private var agregando = false
  @State private var aviso: String?
  @State private var seleccion: String
  @State private var aumento: CGFloat = 1
  @State private var desplazamiento = CGSize.zero
  @GestureState private var ampliando: CGFloat = 1
  @GestureState private var arrastre = CGSize.zero

  init(fotos: [FotoLugar], seleccion: FotoLugar, sitio: Sitio?) {
    self.fotos = fotos
    self.sitio = sitio
    _seleccion = State(initialValue: seleccion.id)
  }

  private var indice: Int { fotos.firstIndex { $0.id == seleccion } ?? 0 }
  private var escala: CGFloat { min(4, max(1, aumento * ampliando)) }

  private func mover(_ paso: Int) {
    guard !agregando, !fotos.isEmpty else { return }
    seleccion = fotos[(indice + paso + fotos.count) % fotos.count].id
    aumento = 1
    desplazamiento = .zero
  }

  private func agregar() {
    guard let sitio, !agregando else { return }
    let foto = fotos[indice]
    agregando = true
    Task {
      defer { agregando = false }
      do {
        try await atlas.agregar(foto, sitio: sitio)
        aviso = "La foto está en el álbum del marco."
      } catch {
        aviso = (error as? Problema)?.localizedDescription ?? "No se pudo añadir la foto. Revisa el Wi-Fi e inténtalo de nuevo."
      }
    }
  }

  private func limitar(_ offset: CGSize, escala: CGFloat, tam: CGSize) -> CGSize {
    let x = tam.width * (escala - 1) * 0.5
    let y = tam.height * (escala - 1) * 0.5
    return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 3) {
          Text(nombre).font(.headline)
          Text(fechaLugar(fotos[indice].fecha)).font(.subheadline).foregroundStyle(.white.opacity(0.78))
        }
        Spacer()
        Button("Cerrar", systemImage: "xmark.circle.fill") { cerrar() }
          .labelStyle(.iconOnly).font(.title2).frame(width: 46, height: 46)
          .accessibilityIdentifier("cerrar-foto-lugar")
      }.padding(.horizontal).padding(.vertical, 8)
      GeometryReader { geo in
        let foto = fotos[indice]
        let centro = CGSize(width: desplazamiento.width + arrastre.width,
                           height: desplazamiento.height + arrastre.height)
        ZStack {
          if let imagen = atlas.imagen(foto, mini: false) ?? atlas.imagen(foto, mini: true) {
            imagen.resizable().scaledToFit()
              .frame(width: geo.size.width, height: geo.size.height)
              .scaleEffect(escala)
              .offset(limitar(centro, escala: escala, tam: geo.size))
              .accessibilityLabel(nombre + ", " + fechaLugar(foto.fecha))
          } else if atlas.descargando {
            ProgressView().tint(.white)
          } else {
            AvisoDeDos(titulo:"Falta la copia de esta foto",
              detalle:atlas.avisoFoto ?? "La descarga no terminó. Conéctate a la red del marco para recuperar la foto.",
              accion:atlas.recuperando ? "Recuperando…" : "Volver a descargar") {
                Task { await atlas.reintentar(foto) }
              }.disabled(atlas.recuperando).padding(20)
          }
        }.frame(width: geo.size.width, height: geo.size.height)
          .clipped().contentShape(Rectangle())
          .onTapGesture(count: 2) {
            withAnimation(.easeInOut(duration: 0.18)) {
              aumento = aumento > 1 ? 1 : 2.5
              desplazamiento = .zero
            }
          }
          .gesture(
            MagnifyGesture().updating($ampliando) { valor, temporal, _ in
              temporal = valor.magnification
            }.onEnded { valor in
              aumento = min(4, max(1, aumento * valor.magnification))
              desplazamiento = limitar(desplazamiento, escala: aumento, tam: geo.size)
            })
          .simultaneousGesture(
            DragGesture(minimumDistance: 12).updating($arrastre) { valor, temporal, _ in
              if aumento > 1 { temporal = valor.translation }
            }.onEnded { valor in
              if aumento > 1 {
                let d = CGSize(width: desplazamiento.width + valor.translation.width,
                               height: desplazamiento.height + valor.translation.height)
                desplazamiento = limitar(d, escala: aumento, tam: geo.size)
              } else if abs(valor.translation.width) > max(48, abs(valor.translation.height) * 1.5) {
                mover(valor.translation.width < 0 ? 1 : -1)
              }
            })
      }
      Button(action: agregar) {
        HStack(spacing: 8) {
          if agregando { ProgressView().tint(.white) }
          else { Image(systemName: "plus.rectangle.on.rectangle") }
          Text(agregando ? "Añadiendo…" : "Añadir al álbum del marco").font(.subheadline.weight(.semibold))
        }.padding(.horizontal, 18).frame(minHeight: 44)
          .background(.white.opacity(0.15), in: Capsule())
      }.disabled(agregando || sitio == nil)
        .accessibilityIdentifier("agregar-foto-lugar")
      HStack(spacing: 30) {
        Button("Foto anterior", systemImage: "chevron.left") { mover(-1) }
          .accessibilityIdentifier("foto-lugar-anterior")
        Text("\(indice + 1) de \(fotos.count)").font(.subheadline.monospacedDigit())
        Button("Foto siguiente", systemImage: "chevron.right") { mover(1) }
          .accessibilityIdentifier("foto-lugar-siguiente")
      }.labelStyle(.iconOnly).font(.title3).padding(.vertical, 4)
        .disabled(agregando || fotos.count < 2)
    }
    .buttonStyle(BotonVisor()).foregroundStyle(.white)
    .background(Color.black.ignoresSafeArea())
    .alert("Álbum del marco", isPresented: Binding(
      get: { aviso != nil }, set: { if !$0 { aviso = nil } }
    )) {
      Button("Aceptar", role: .cancel) {}
    } message: { Text(aviso ?? "") }
  }
  private struct BotonVisor: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      configuration.label.frame(minWidth: 46, minHeight: 46)
        .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.5 : 1)
    }
  }
}
