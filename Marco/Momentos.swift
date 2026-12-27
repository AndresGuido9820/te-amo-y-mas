import PhotosUI
import SwiftUI

struct Momento: Identifiable {
  let id, titulo, fecha, texto, dibujo: String
  var claves: [String] { id == "cabana" ? [id, "cabana2", "cabana3"] : [id] }
  static let todos = [
    Momento(id: "cabana", titulo: "La montaña", fecha: "Para recordar",
            texto: "Una noche en la montaña.", dibujo: "Cabana"),
    Momento(id: "isla", titulo: "La isla", fecha: "Para recordar",
            texto: "Una mañana frente al mar.", dibujo: "Isla"),
    Momento(id: "navidad", titulo: "Navidad", fecha: "Para recordar",
            texto: "Las luces de diciembre.", dibujo: "Navidad"),
    Momento(id: "cumple", titulo: "Cumpleaños", fecha: "Para recordar",
            texto: "Un deseo para el próximo año.", dibujo: "Cumple"),
    Momento(id: "mes", titulo: "Otro mes contigo", fecha: "Para recordar",
            texto: "Un día para celebrar.", dibujo: "Mes"),
    Momento(id: "monte", titulo: "Entre los árboles", fecha: "Para recordar",
            texto: "Una caminata por el bosque.", dibujo: "Bosque"),
    Momento(id: "fin", titulo: "La última del año", fecha: "Para recordar",
            texto: "Un recuerdo para cerrar el año.", dibujo: "Abrazo"),
  ]
}

struct EntradaMomentos: View {
  @EnvironmentObject private var marco: Marco
  var body: some View {
    Button { marco.mostrandoMomentos = true } label: {
      HStack(spacing: 6) {
        Image("Carta").renderingMode(.original).resizable().scaledToFit()
          .frame(width: 24, height: 24).accessibilityHidden(true)
        Text("Momentos").font(.subheadline.weight(.semibold))
        Image(systemName: "chevron.right").font(.caption2.weight(.bold))
      }.frame(minHeight: 44).contentShape(Rectangle())
    }.buttonStyle(.plain).foregroundStyle(Color("Bosque")).accessibilityIdentifier("momentos")

  }
}

struct Momentos: View {
  @Environment(\.dismiss) private var cerrar
  @EnvironmentObject var pareja: Pareja
  @State private var pagina = 0
  private var todos: [Momento] { Momento.todos }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        #if os(iOS)
          TabView(selection: $pagina) {
            ForEach(todos.indices, id: \.self) { i in
              Postal(momento: todos[i]).tag(i)
            }
          }.tabViewStyle(.page(indexDisplayMode: .never))
        #else
          Postal(momento: todos[pagina]).id(pagina)
        #endif
        HStack {
          Button("Recuerdo anterior", systemImage: "chevron.left") {
            withAnimation { pagina = (pagina + todos.count - 1) % todos.count }
          }.accessibilityIdentifier("momento-anterior")
          Spacer()
          Text("\(pagina + 1) de \(todos.count)").monospacedDigit()
            .font(.subheadline).foregroundStyle(.secondary)
          Spacer()
          Button("Recuerdo siguiente", systemImage: "chevron.right") {
            withAnimation { pagina = (pagina + 1) % todos.count }
          }.accessibilityIdentifier("momento-siguiente")
        }.buttonStyle(Relevo()).labelStyle(.iconOnly).padding(.horizontal, 18)
          .foregroundStyle(Color("Bosque")).padding(.bottom, 5)
      }
      .background(Color("Papel").ignoresSafeArea())
      .navigationTitle("Nuestros momentos")
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement:.confirmationAction) {
          Button("Listo") { cerrar() }.accessibilityIdentifier("cerrar-momentos")
        }
      }
    }.tint(Color(pareja.color))
  }

  private struct Relevo: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      configuration.label.frame(width: 48, height: 48).contentShape(Rectangle())
        .opacity(configuration.isPressed ? 0.35 : 1)
    }
  }
}

private struct Postal: View {
  @EnvironmentObject var atlas: Atlas
  let momento: Momento
  @EnvironmentObject var pareja: Pareja
  @State private var elegida: PhotosPickerItem?
  @State private var cargando = false
  @State private var aviso = false
  @State private var quitar = false
  @State private var seleccion: String?
  @State private var adicional: PhotosPickerItem?
  @State private var claveQuitar = ""
  private var disponibles: [String] { momento.claves.filter { pareja.postales[$0] != nil } }
  private var clave: String {
    if let seleccion, disponibles.contains(seleccion) { return seleccion }
    return disponibles.first ?? momento.id
  }
  var body: some View {
    let accion = pareja.postales[clave] == nil ? "Añadir una foto" : "Cambiar la foto"
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Image(momento.dibujo).renderingMode(.original).resizable().scaledToFit()
          .frame(maxWidth: .infinity).aspectRatio(1.8, contentMode: .fit)
          .background(Color("Rosa")).clipShape(RoundedRectangle(cornerRadius: 15))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 5) {
          Text(momento.fecha).font(.subheadline.weight(.medium)).foregroundStyle(Color("Bosque"))
          Text(momento.titulo).font(.system(.largeTitle, design: .serif, weight: .bold))
            .foregroundStyle(Color("Cacao")).accessibilityIdentifier("postal-" + momento.id)
          Text(momento.texto).font(.body).fixedSize(horizontal: false, vertical: true)
        }
        if momento.id == "isla", disponibles.isEmpty,
           let sitio=atlas.sitios.first(where:{ $0.id == "isla" }), let foto=sitio.fotos.first,
           let portada=atlas.imagen(foto,mini:false) {
          portada.resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:320)
            .accessibilityLabel("Juntos en el mar de La isla")
          Label("La isla · " + String(sitio.fotos.count) + " fotos en Lugares",systemImage:"map")
            .font(.footnote).foregroundStyle(Color("Bosque"))
        }
        if disponibles.count > 1 {
          HStack(spacing: 12) {
            ForEach(disponibles, id: \.self) { id in
              if let datos = pareja.postales[id], let previa = imagen(datos) {
                Button { seleccion = id } label: {
                  previa.resizable().scaledToFill().frame(width: 66, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(pareja.color), lineWidth: id == clave ? 3 : 0))
                }.buttonStyle(.plain).disabled(cargando)
                  .accessibilityLabel("Foto " + String((momento.claves.firstIndex(of: id) ?? 0) + 1))
                  .accessibilityAddTraits(id == clave ? .isSelected : [])
              }
            }
          }
        }
        if let bytes = pareja.postales[clave], let foto = imagen(bytes) {
          foto.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 355)
            .accessibilityLabel("Nuestra foto en " + momento.titulo)
        }
        HStack {
          PhotosPicker(selection: $elegida, matching: .images) {
            Label(accion, systemImage: "photo.badge.plus")
          }.disabled(cargando).frame(minHeight: 44)
          if !disponibles.isEmpty, disponibles.count < momento.claves.count {
            PhotosPicker(selection: $adicional, matching: .images) {
              Image(systemName: "plus.circle").font(.title3)
                .accessibilityLabel("Añadir otra foto a este momento")
            }.disabled(cargando).frame(width: 44, height: 44)
          }
          if cargando { ProgressView() }
          Spacer()
          if pareja.postales[clave] != nil {
            Button("Quitar", role: .destructive) { claveQuitar = clave; quitar = true }.disabled(cargando)
          }
        }
        Text(pareja.ensayo ? "Solo en esta prueba." : "Esta foto se comparte entre los iPhone vinculados. Queda fuera del álbum de la pantalla.").font(.footnote).foregroundStyle(.secondary)
      }.padding(20)
    }
    .onChange(of: elegida) { _, item in
      if let item { guardar(item, en: clave) }
    }
    .onChange(of: adicional) { _, item in
      if let item, let libre = momento.claves.first(where: { pareja.postales[$0] == nil }) {
        guardar(item, en: libre)
      }
    }
    .confirmationDialog("¿Quitar esta foto del recuerdo?", isPresented: $quitar, titleVisibility: .visible) {
      Button("Quitar del recuerdo", role: .destructive) {
        do { try pareja.asignar(nil, a: claveQuitar) } catch { aviso = true }
      }
    }
    message: { Text("Se quitará del recuerdo en ambos teléfonos al sincronizar.") }
    .alert("No pude actualizar la foto", isPresented: $aviso) { Button("Aceptar") {} }
  }

  private func guardar(_ item: PhotosPickerItem, en destino: String) {
    cargando = true
    let anterior = pareja.postales[destino]
    Task {
      defer { cargando = false; elegida = nil; adicional = nil }
      do {
        guard let original = try await item.loadTransferable(type: Data.self) else { throw Problema.foto }
        let jpeg = try await Task.detached { try Servicio.preparar(original, limite: 1440) }.value
        guard pareja.postales[destino] == anterior else { throw Problema.foto }
        try pareja.asignar(jpeg, a: destino)
        seleccion = destino
      } catch { aviso = true }
    }
  }
}
