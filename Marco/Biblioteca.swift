import PhotosUI
import SwiftUI

private struct ReproductorBoton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .frame(width: 48, height: 48)
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.45 : 1)
  }
}

struct Biblioteca: View {
  let a: Album
  @EnvironmentObject var m: Marco
  @State private var tinta = PreferenciasLocales.actual.tinta
  @State private var editarPareja = false
  @State private var favoritas = PreferenciasLocales.actual.favoritas
  @State private var ampliar = false
  @State private var programar = false
  @State private var ordenar = false
  @State private var seleccionando = false
  @State private var elegidas: [PhotosPickerItem] = []
  private struct Seleccion: Identifiable {
    let id = UUID()
    let items: [PhotosPickerItem]
  }
  @State private var editar: Seleccion?
  @State private var eliminar: Foto?
  private var fotos: [Foto] { favoritas ? a.photos.filter(\.favorite) : a.photos }
  private func abrirSeleccion() {
    // Fotos puede entregar los elementos antes o después de cerrar su selector.
    guard !seleccionando, editar == nil, !elegidas.isEmpty else { return }
    editar = Seleccion(items: elegidas)
  }
  @ViewBuilder private var agregar: some View {
    if Marco.ensayo {
      Button("Añadir muestra", systemImage: "plus") {
        editar = Seleccion(items: [PhotosPickerItem(itemIdentifier: "muestra")])
      }.accessibilityIdentifier("muestra")
    } else {
      Button("Añadir fotos", systemImage: "plus") {
        seleccionando = true
      }
      .photosPicker(
        isPresented: $seleccionando, selection: $elegidas, maxSelectionCount: 24,
        selectionBehavior: .ordered, matching: .images
      )
      .onChange(of: seleccionando) { _, _ in abrirSeleccion() }
      .onChange(of: elegidas) { _, _ in abrirSeleccion() }
    }
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        FirmaPareja(editar: $editarPareja)
        if let actual = a.actual {
          cabecera(actual)
        } else {
          HStack(spacing:24) { EntradaMomentos(); EntradaLugares() }
          ContentUnavailableView(
            "El álbum está vacío", systemImage: "photo.on.rectangle",
            description: Text("Toca + para añadir fotos del iPhone."))
        }
        Divider()
        HStack(spacing: 16) {
          Text(favoritas ? "Favoritas" : "Álbum")
            .font(.system(.title3, design: .serif, weight: .bold)).foregroundStyle(Color("Cacao"))
          Spacer()
          Button { favoritas.toggle() } label: {
            HStack(spacing: 4) {
              Image("Besito").renderingMode(.original).resizable().scaledToFit()
                .frame(width: 26, height: 26).accessibilityHidden(true)
              Text(favoritas ? "Todas" : "Favoritas")
            }.frame(minHeight: 44)
          }.foregroundStyle(Color("Bosque"))
          Button("Ordenar") { ordenar = true }.disabled(a.photos.count < 2)
        }.padding(.horizontal).frame(minHeight: 60)
        if favoritas && fotos.isEmpty {
          Text("Toca el corazón de una foto para guardarla aquí.").foregroundStyle(.secondary)
            .padding()
        }
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2
        ) {
          ForEach(fotos) { p in
            Button {
              m.accion("show", ["id": p.id])
            } label: {
              Remota(foto: p, tipo: .thumb).aspectRatio(1, contentMode: .fit).contentShape(Rectangle())
                .overlay {
                  if p.id == a.current { Rectangle().strokeBorder(Color("Acento"), lineWidth: 3) }
                }
                .overlay(alignment: .bottomLeading) {
                  if p.favorite {
                    Image(systemName: "heart.fill").foregroundStyle(.white).shadow(radius: 2)
                      .padding(7).font(.caption)
                  }
                }
            }.buttonStyle(.plain).accessibilityLabel(p.name).accessibilityIdentifier(
              "foto-" + p.name
            )
            .contextMenu {
              corazon(p)
              Button("Eliminar del álbum", systemImage: "trash", role: .destructive) {
                eliminar = p
              }
            }
          }
        }
      }
    }
    .onChange(of: tinta) { _, valor in PreferenciasLocales.actual.tinta = valor }
    .onChange(of: favoritas) { _, valor in PreferenciasLocales.actual.favoritas = valor }
    .refreshable {
      await m.actualizar()
      m.intento += 1
    }
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Programar carrusel", systemImage: "clock") { programar = true }
          .accessibilityIdentifier("horario")
      }
      ToolbarItem(placement: .primaryAction) { agregar }
    }
    .sheet(isPresented: $editarPareja) { Nosotros() }
    .sheet(isPresented: $programar) { Horario(a: a) }
    .sheet(isPresented: $ordenar) { Orden() }
    .sheet(
      item: $editar,
      onDismiss: {
        elegidas = []
      }
    ) { lote in Editor(fotos: lote.items) }
    .sheet(isPresented: $ampliar) {
      if let foto = m.album?.actual { Detalle(foto: foto, tinta: $tinta) }
    }
    .confirmationDialog(
      "¿Eliminar del álbum?",
      isPresented: Binding(get: { eliminar != nil }, set: { if !$0 { eliminar = nil } }),
      titleVisibility: .visible, presenting: eliminar
    ) { foto in
      Button("Eliminar", role: .destructive) { m.accion("delete", ["id": foto.id]) }
    } message: { _ in
      Text("El original seguirá en Fotos del iPhone.")
    }
  }

  private func corazon(_ foto: Foto) -> some View {
    Button(
      foto.favorite ? "Quitar de favoritas" : "Marcar favorita",
      systemImage: foto.favorite ? "heart.fill" : "heart"
    ) {
      m.accion("favorite", ["id": foto.id, "favorite": !foto.favorite])
    }
  }
  private func cabecera(_ p: Foto) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        EntradaMomentos()
        EntradaLugares()
        Spacer(minLength: 0)
        Text(Marco.ensayo ? "Álbum de prueba" : a.simulation ? "Simulación" : a.displayStatus)
          .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
          .fixedSize(horizontal: false, vertical: true)
      }.padding(.horizontal).padding(.bottom, 4)
      Remota(foto: p, tipo: tinta ? .ink : .photo).aspectRatio(5.0 / 3, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { ampliar = true }
        .gesture(
          DragGesture(minimumDistance: 25).onEnded { g in
            let dx = g.translation.width
            guard abs(dx) > 60, abs(dx) > abs(g.translation.height) * 2, a.photos.count > 1 else {
              return
            }
            m.accion(dx < 0 ? "next" : "prev")
          }
        ).accessibilityIdentifier("principal").accessibilityAddTraits(.isButton).accessibilityAction
      { ampliar = true }
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text(p.name).accessibilityIdentifier("actual").font(.title3.bold()).lineLimit(1)
          Text(
            "\(a.posicion) de \(a.photos.count) · \(tinta ? "Tinta":(p.tone == "color" ? "Fotografía":"Vista previa"))"
          ).font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer()
        Button(tinta ? "Ver foto" : "Ver tinta") { tinta.toggle() }
        corazon(p).labelStyle(.iconOnly).font(.title2).frame(minWidth: 44, minHeight: 44)
      }.padding([.horizontal, .top])
      HStack(spacing: 22) {
        Button("Anterior", systemImage: "backward.fill") { m.accion("prev") }.disabled(
          a.photos.count < 2)
        Button(
          a.playing ? "Pausar" : "Reproducir", systemImage: a.playing ? "pause.fill" : "play.fill"
        ) {
          m.accion(a.playing ? "pause" : "play")
        }.font(.title).disabled(!a.playing && a.photos.count < 2)
        Button("Siguiente", systemImage: "forward.fill") { m.accion("next") }.disabled(
          a.photos.count < 2)
      }.font(.title2).labelStyle(.iconOnly).foregroundStyle(Color("Bosque")).buttonStyle(ReproductorBoton())
      .frame(minHeight: 66).disabled(m.enCurso != nil)
      Button {
        programar = true
      } label: {
        HStack(spacing: 6) {
          Image("Brote").renderingMode(.original).resizable().scaledToFit()
          .frame(width: 26, height: 26).accessibilityHidden(true)
        Text(
          "\(a.playing ? "En reproducción":"En pausa") · Cada \(duracion(a.interval))\(a.shuffle ? " · Aleatorio":"")"
        )
        .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
        }
      }.padding(.bottom, 6)
    }
  }
}

struct Detalle: View {
  let foto: Foto
  @Binding var tinta: Bool
  @State private var escala: CGFloat = 1
  @State private var base: CGFloat = 1
  @Environment(\.dismiss) private var salir
  var body: some View {
    NavigationStack {
      GeometryReader { geo in
        ScrollView([.horizontal, .vertical]) {
          Remota(foto: foto, tipo: tinta ? .ink : .photo)
            .frame(width: geo.size.width * escala, height: geo.size.width * 0.6 * escala)
            .onTapGesture(count: 2) {
              escala = escala == 1 ? 2.5 : 1
              base = escala
            }
            .frame(minHeight: geo.size.height)
        }.simultaneousGesture(
          MagnifyGesture().onChanged { v in escala = min(4, max(1, base * v.magnification)) }
            .onEnded { _ in base = escala })
      }
      Button(tinta ? "Ver foto" : "Ver tinta") { tinta.toggle() }.padding()
        .navigationTitle(foto.name).toolbar { Button("Listo") { salir() } }
    }
  }
}
