import SwiftUI

struct RutaDeDos: View {
  let sitios: Int
  let fotos: Int

  private var lugares: String { sitios == 1 ? "1 lugar" : "\(sitios) lugares" }
  private var recuerdos: String { fotos == 1 ? "1 foto" : "\(fotos) fotos" }

  private var encabezado: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text("Nuestro mapa")
        .font(.system(.title2, design: .serif, weight: .semibold))
        .foregroundStyle(Color("Cacao"))
      Text(verbatim: lugares + "  ·  " + recuerdos)
        .font(.subheadline.weight(.medium).monospacedDigit())
        .foregroundStyle(Color("Bosque"))
    }
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 4) {
        encabezado.fixedSize()
        Spacer(minLength: 0)
        CaminitoDeDos().frame(minWidth: 106, maxWidth: 182).frame(height: 90)
      }
      VStack(alignment: .leading, spacing: 4) {
        encabezado.fixedSize(horizontal: false, vertical: true)
        CaminitoDeDos().frame(width: 164, height: 80)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Nuestro mapa, \(lugares), \(recuerdos)")
    .accessibilityAddTraits(.isHeader)
  }
}

// Una postal en miniatura. El dibujo y el sello comparten el mismo sistema de coordenadas.
private struct CaminitoDeDos: View {
  var body: some View {
    GeometryReader { g in
      let escala = min(g.size.width / 168, g.size.height / 82)
      ZStack(alignment: .topLeading) {
        Canvas { ctx, _ in
          let bosque = Color("Bosque"), tinta = Color("Cacao"), hilo = Color("Acento")
          let esmeralda = Color(red: 0.13, green: 0.40, blue: 0.32)
          let agua = Color(red: 0.19, green: 0.70, blue: 0.70)
          let arena = Color(red: 1, green: 0.84, blue: 0.52)
          let barro = Color(red: 0.75, green: 0.32, blue: 0.22)
          let madera = Color(red: 0.32, green: 0.18, blue: 0.13)
          func punto(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
          func linea(_ p: Path, _ tono: Color, _ grosor: CGFloat = 1.6) {
            ctx.stroke(p, with: .color(tono),
                       style: StrokeStyle(lineWidth: grosor, lineCap: .round, lineJoin: .round))
          }
          func mancha(_ p: Path, _ tono: Color) { ctx.fill(p, with: .color(tono)) }
          func disco(_ x: CGFloat, _ y: CGFloat, _ radio: CGFloat, _ tono: Color) {
            mancha(Path(ellipseIn: CGRect(x: x-radio, y: y-radio, width: 2*radio, height: 2*radio)), tono)
          }
          func forma(_ vertices: [CGPoint]) -> Path {
            var p = Path()
            p.addLines(vertices)
            p.closeSubpath()
            return p
          }

          // Sendero continuo en el corazón y punteado hacia los dos destinos.
          let sendero = Path { p in
            p.move(to: punto(31, 26))
            p.addCurve(to: punto(79, 26), control1: punto(47, -1), control2: punto(71, 39))
            p.move(to: punto(88, 24))
            p.addCurve(to: punto(141, 24), control1: punto(106, 9), control2: punto(120, 1))
          }
          ctx.stroke(sendero, with: .color(hilo),
                     style: StrokeStyle(lineWidth: 1.65, lineCap: .round, dash: [3.4, 4]))
          linea(Path { p in
            p.move(to: punto(79, 26))
            p.addCurve(to: punto(97, 11), control1: punto(88, 24), control2: punto(98, 18))
            p.addCurve(to: punto(84, 12), control1: punto(96, 3), control2: punto(86, 4))
            p.addCurve(to: punto(71, 15), control1: punto(79, 4), control2: punto(68, 7))
            p.addCurve(to: punto(88, 28), control1: punto(73, 22), control2: punto(81, 25))
          }, hilo, 2.1)
          disco(31, 26, 2.3, hilo)
          disco(141, 24, 2.3, hilo)

          // Mar, banco de arena y palmera de La isla.
          disco(43, 40, 8, arena)
          mancha(Path { p in
            p.move(to: punto(3, 54))
            p.addCurve(to: punto(64, 51), control1: punto(19, 49), control2: punto(38, 57))
            p.addQuadCurve(to: punto(3, 54), control: punto(28, 77))
          }, agua.opacity(0.63))
          mancha(Path { p in
            p.move(to: punto(9, 59))
            p.addQuadCurve(to: punto(54, 58), control: punto(27, 43))
            p.addQuadCurve(to: punto(9, 59), control: punto(27, 65))
          }, arena)
          linea(Path { p in
            p.move(to: punto(9, 66))
            p.addCurve(to: punto(53, 65), control1: punto(19, 72), control2: punto(37, 61))
            p.move(to: punto(18, 72)); p.addLine(to: punto(31, 72))
          }, agua, 2)
          linea(Path { p in
            p.move(to: punto(29, 56))
            p.addQuadCurve(to: punto(20, 35), control: punto(24, 39))
          }, tinta, 2.8)
          for v in [punto(2, 40), punto(8, 26), punto(20, 20), punto(35, 29), punto(38, 42), punto(14, 48)] {
            let centro = punto(20, 35)
            let x = (v.x + centro.x)/2, y = (v.y + centro.y)/2
            let giro: CGFloat = v.x > centro.x ? 1 : -1
            mancha(Path { p in
              p.move(to: centro)
              p.addQuadCurve(to: v, control: punto(x + 4*giro, y - 11))
              p.addQuadCurve(to: centro, control: punto(x + giro, y - 2))
            }, bosque)
          }

          // La montaña, con las líneas de madera de la cabaña y sus ventanales.
          mancha(Path { p in
            p.move(to: punto(95, 62))
            p.addQuadCurve(to: punto(166, 63), control: punto(136, 29))
            p.addQuadCurve(to: punto(95, 62), control: punto(139, 85))
          }, bosque.opacity(0.19))
          for (x,y,h) in [(113,37,25), (154,30,34), (162,42,22)] {
            let a = CGFloat(x), b = CGFloat(y), alto = CGFloat(h), ancho = alto*0.25
            mancha(forma([punto(a,b), punto(a-ancho,b+alto*0.55), punto(a-ancho*0.4,b+alto*0.51),
                          punto(a-ancho*1.26,b+alto), punto(a+ancho*1.26,b+alto),
                          punto(a+ancho*0.4,b+alto*0.51), punto(a+ancho,b+alto*0.55)]), bosque)
          }
          mancha(forma([punto(115,62),punto(132,33),punto(149,62)]),barro)
          mancha(forma([punto(124,60),punto(132,42),punto(140,60)]),arena)
          linea(Path { p in
            p.move(to: punto(132,43)); p.addLine(to: punto(132,61))
            p.move(to: punto(126,53)); p.addLine(to: punto(138,53))
          },madera,1.35)
          linea(Path { p in
            p.move(to: punto(113,62)); p.addLine(to: punto(132,32)); p.addLine(to: punto(151,62))
            p.move(to: punto(115,63)); p.addLine(to: punto(150,63))
          },tinta,2.5)
          linea(Path { p in
            p.move(to: punto(123,68)); p.addQuadCurve(to: punto(159,68), control: punto(140,73))
          },esmeralda,2)
        }.frame(width:168,height:82)
        Image("Abrazo").renderingMode(.original).resizable().scaledToFit()
          .frame(width:68,height:48).offset(x:49,y:32)
      }
      .frame(width:168,height:82)
      .scaleEffect(escala)
      .position(x:g.size.width/2,y:g.size.height/2)
    }
    .accessibilityHidden(true)
  }
}

struct AvisoDeDos: View {
  let titulo: String
  let detalle: String
  let accion: String
  let reintentar: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 9) {
        SenalDeDos().frame(width: 36, height: 30).accessibilityHidden(true)
        Text(titulo).font(.headline).foregroundStyle(Color("Cacao"))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
      }
      Text(detalle)
        .font(.subheadline)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
      Button(action: reintentar) {
        HStack(spacing: 7) {
          Image(systemName: "arrow.clockwise").accessibilityHidden(true)
          Text(accion).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color("Bosque"))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    .multilineTextAlignment(.leading)
    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color("Acento").opacity(0.065), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .accessibilityElement(children: .contain)
  }
}

private struct SenalDeDos: View {
  var body: some View {
    Canvas { ctx, _ in
      var ondas = Path()
      ondas.move(to: CGPoint(x: 3, y: 9))
      ondas.addQuadCurve(to: CGPoint(x: 33, y: 9), control: CGPoint(x: 18, y: -4))
      ondas.move(to: CGPoint(x: 8, y: 13))
      ondas.addQuadCurve(to: CGPoint(x: 28, y: 13), control: CGPoint(x: 18, y: 5))
      ctx.stroke(ondas, with: .color(Color("Bosque")),
                 style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
      var corazon = Path()
      corazon.move(to: CGPoint(x: 18, y: 28))
      corazon.addCurve(to: CGPoint(x: 10, y: 18), control1: CGPoint(x: 15, y: 26), control2: CGPoint(x: 9, y: 22))
      corazon.addCurve(to: CGPoint(x: 18, y: 17), control1: CGPoint(x: 11, y: 14), control2: CGPoint(x: 15, y: 14))
      corazon.addCurve(to: CGPoint(x: 26, y: 18), control1: CGPoint(x: 20, y: 13), control2: CGPoint(x: 26, y: 14))
      corazon.addQuadCurve(to: CGPoint(x: 18, y: 28), control: CGPoint(x: 27, y: 23))
      ctx.fill(corazon, with: .color(Color("Acento")))
    }
  }
}
