import Foundation
import PhotosUI
import SwiftUI

@MainActor
struct Nosotros: View {
  @EnvironmentObject var pareja: Pareja
  @Environment(\.dismiss) private var cerrar
  @State private var foto: PhotosPickerItem?
  @State private var recuerdo: PhotosPickerItem?
  @State private var frase = ""
  @FocusState private var escribiendo: Bool
  @State private var trabajo: String?
  @State private var aviso: String?
  @State private var quitar = false
  private var limpia: String { frase.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var ocupada: Bool { trabajo != nil }

  var body: some View {
    let accionPortada = pareja.portada == nil ? "Elegir nuestra foto" : "Cambiar nuestra foto"
    NavigationStack {
      List {
        Section {
          portada.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
          if !pareja.otras.isEmpty {
            HStack(spacing: 10) {
              ForEach(pareja.otras.indices, id: \.self) { indice in
                if let foto = imagen(pareja.otras[indice]) {
                  Button {
                    do { try pareja.intercambiar(indice) }
                    catch { aviso = "No se pudo cambiar la portada." }
                  } label: {
                    foto.resizable().scaledToFill().frame(width: 68, height: 82)
                      .clipped().clipShape(RoundedRectangle(cornerRadius: 7))
                  }.buttonStyle(.plain).accessibilityLabel("Usar foto " + String(indice + 2))
                }
              }
              Text("Toca una foto para ponerla de portada.").font(.footnote).foregroundStyle(.secondary)
            }
          }
          PhotosPicker(selection: $foto, matching: .images) {
            Label(accionPortada, systemImage: "photo.badge.plus")
          }.accessibilityIdentifier("elegir-portada")
          if pareja.portada != nil || !pareja.otras.isEmpty {
            if pareja.otras.count < 2 {
              PhotosPicker(selection: $recuerdo, matching: .images) {
                Label("Añadir otra foto", systemImage: "photo.stack")
              }.accessibilityIdentifier("agregar-memoria")
            }
            Button(pareja.otras.isEmpty ? "Quitar foto" : "Quitar fotos del tema", role: .destructive) { quitar = true }
              .accessibilityIdentifier("quitar-portada")
          }
        } footer: {
          if pareja.ensayo {
            Text("Solo en esta prueba.").font(.footnote)
          } else {
            VStack(alignment: .leading, spacing: 6) {
              Label("Las fotos, la frase y el estilo se comparten entre los iPhone vinculados mediante el marco. Quedan fuera del álbum de la pantalla.", systemImage: "lock.fill")
              Text(pareja.estado).fontWeight(.medium).accessibilityIdentifier("estado-pareja")
            }.font(.footnote)
          }
        }
        if !pareja.diferencias.isEmpty {
          Section("Elige qué versión compartir") {
            ForEach(pareja.diferencias.values.sorted { $0.id < $1.id }) { diferencia in
              DiferenciaPareja(opcion: diferencia)
            }
          }
        }
        Section("Una frase para los dos") {
          TextField("Escribe una frase", text: $frase)
            .submitLabel(.done).onSubmit { usar(limpia) }
            .focused($escribiendo).onChange(of: frase) { _, texto in frase = String(texto.prefix(72)) }
            .accessibilityIdentifier("frase-propia")
          Button("Usar mi frase", systemImage: "checkmark.circle") {
            usar(limpia)
          }.disabled(limpia.isEmpty).accessibilityIdentifier("guardar-frase")
        }
        Section("Nuestro sello") {
          HStack(spacing: 4) {
            ForEach(Pareja.sellos, id: \.self) { nombre in
              Button {
                withAnimation(.easeOut(duration: 0.2)) { pareja.elegirSello(nombre) }
              } label: {
                Image(nombre).renderingMode(.original).resizable().scaledToFit()
                  .frame(maxWidth: .infinity).frame(height: 42).padding(4)
                  .background(pareja.sello == nombre ? Color("Rosa") : .clear,
                              in: RoundedRectangle(cornerRadius: 12))
              }.buttonStyle(.plain).accessibilityLabel(nombre)
                .accessibilityIdentifier("sello-" + nombre)
                .accessibilityAddTraits(pareja.sello == nombre ? .isSelected : [])
            }
          }
          Picker("Color de los botones", selection: Binding(
            get: { pareja.color }, set: { pareja.elegirColor($0) })) {
              Text("Cereza").tag("Acento")
              Text("Bosque").tag("Bosque")
              Text("Cacao").tag("Cacao")
          }.pickerStyle(.menu)
        }
      }.scrollContentBackground(.hidden).background(Color("Papel").ignoresSafeArea())
      #if os(iOS)
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("Nosotros")
      .disabled(ocupada)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Listo") {
            if !limpia.isEmpty { usar(limpia) }
            cerrar()
          }.disabled(ocupada)
            .accessibilityIdentifier("cerrar-nosotros")
        }
      }
      .overlay {
        if let trabajo {
          ProgressView(trabajo).padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
      }
      .onChange(of: foto) { _, nueva in
        if let nueva { cargarFoto(nueva) }
      }
      .onChange(of: recuerdo) { _, nueva in
        if let nueva { cargarFoto(nueva, adicional: true) }
      }
      .alert("¿Quitar las fotos del tema?", isPresented: $quitar) {
        Button("Quitar", role: .destructive) { pareja.quitarFoto() }
        Button("Cancelar", role: .cancel) {}
      } message: { Text("Se quitarán del tema en ambos teléfonos al sincronizar. Los originales seguirán en Fotos.") }
      .alert("Nosotros", isPresented: Binding(
        get: { aviso != nil }, set: { if !$0 { aviso = nil } }
      )) {
        Button("Aceptar", role: .cancel) {}
      } message: { Text(aviso ?? "") }
    }
    .tint(Color(pareja.color))
    .sensoryFeedback(.selection, trigger: pareja.sello)
    .interactiveDismissDisabled(ocupada)
  }

  private var portada: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Spacer()
        Image(pareja.sello).renderingMode(.original).resizable().scaledToFit()
          .frame(width: 65, height: 50).accessibilityHidden(true)
      }
      Spacer(minLength: 58)
      Text("Nuestro álbum").font(.subheadline.weight(.semibold))
      Text(pareja.frase.isEmpty ? "Nuestra historia" : pareja.frase)
        .font(.system(.title2, design: .serif, weight: .medium)).fixedSize(horizontal: false, vertical: true)
    }
    .foregroundStyle(.white)
    .padding(20)
    .frame(maxWidth: .infinity, minHeight: 212, alignment: .bottomLeading)
    .background {
      ZStack {
        LinearGradient(
          colors: [Color(red: 0.18, green: 0.44, blue: 0.35), Color(red: 0.12, green: 0.26, blue: 0.22)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        if let bytes = pareja.portada, let imagen = imagen(bytes) {
          GeometryReader { geo in
            imagen.resizable().scaledToFill()
              .frame(width: geo.size.width, height: geo.size.height).clipped()
          }
        }
        LinearGradient(colors: [.black.opacity(0.16), .black.opacity(0.73)],
                       startPoint: .top, endPoint: .bottom)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("vista-nosotros")
  }

  private func usar(_ texto: String) {
    guard !texto.isEmpty else { return }
    escribiendo = false
    pareja.elegir(texto)
    frase = ""
  }

  private func cargarFoto(_ item: PhotosPickerItem, adicional: Bool = false) {
    trabajo = "Preparando la portada…"
    Task {
      defer { trabajo = nil; foto = nil; recuerdo = nil }
      do {
        guard let bytes = try await item.loadTransferable(type: Data.self), !bytes.isEmpty else {
          throw CocoaError(.fileReadCorruptFile)
        }
        let jpg = try await Task.detached(priority: .userInitiated) {
          try Servicio.preparar(bytes, limite: 1280)
        }.value
        if adicional { try pareja.agregarMemoria(jpg) }
        else { try pareja.guardarFoto(jpg) }
      } catch {
        aviso = "No se pudo usar esa foto. Comprueba que esté descargada en Fotos."
      }
    }
  }
}

private struct DiferenciaPareja: View {
  @EnvironmentObject var pareja: Pareja
  let opcion: Pareja.Diferencia

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(opcion.titulo).font(.headline)
      Text("Los dos cambiaron este detalle. Elige la versión que quedará en ambos teléfonos.")
        .font(.subheadline).foregroundStyle(.secondary)
      HStack(alignment: .top, spacing: 12) {
        alternativa("Este iPhone", pareja.dato(opcion.id), local: true)
        alternativa("Marco", opcion.dato, local: false)
      }
    }.padding(.vertical, 6)
  }

  private func alternativa(_ titulo: String, _ bytes: Data, local: Bool) -> some View {
    VStack(spacing: 8) {
      Text(titulo).font(.caption.weight(.semibold))
      if bytes.isEmpty {
        Text("Eliminada").foregroundStyle(.secondary)
      } else if ["frase", "color", "sello"].contains(opcion.id) {
        Text(String(decoding: bytes.prefix(512), as: UTF8.self)).font(.subheadline)
      } else if let foto = imagen(bytes) {
        foto.resizable().scaledToFit().frame(maxHeight: 110)
          .clipShape(RoundedRectangle(cornerRadius: 8))
      }
      Button("Elegir") { pareja.resolver(opcion, conservarLocal: local) }
        .buttonStyle(.bordered)
        .accessibilityLabel("Elegir " + titulo + " para " + opcion.titulo)
    }.frame(maxWidth: .infinity)
  }
}
