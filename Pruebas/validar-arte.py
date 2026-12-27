"""Desde Marco-iPhone: python3 -B Pruebas/validar-arte.py. Solo lectura."""
import json
import math
import re
import sys
from pathlib import Path
from xml.etree import ElementTree as XML

ESCENAS = ("Cabana", "Isla", "Bosque", "Navidad", "Cumple", "Mes")
NOMBRES = ("Abrazo", "Besito", "Brote", "Carta", "Latido") + ESCENAS
SVG = "{http://www.w3.org/2000/svg}"
XLINK = "{http://www.w3.org/1999/xlink}href"
ELEMENTOS = frozenset("""
svg g defs path circle ellipse rect line polyline polygon linearGradient
radialGradient stop clipPath mask use symbol
""".split())
NUMERO = r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?"
REF = re.compile(r"#[A-Za-z_][\w.-]*")
URL_LOCAL = re.compile(r"""url\(\s*(['"]?)(#[A-Za-z_][\w.-]*)\1\s*\)""", re.I)


def exigir(condicion, motivo):
    if not condicion:
        raise ValueError(motivo)


def verificar_svg(datos, escena=False):
    xml = datos.decode("utf-8-sig").strip()
    xml = re.sub(r"^<\?xml\s+[^?]*\?>", "", xml, count=1)
    exigir("<!" not in xml and "<?" not in xml, "declaración, comentario o instrucción no permitida")
    raiz = XML.fromstring(xml)
    exigir(raiz.tag in ("svg", SVG + "svg"), "se requiere raíz SVG")
    caja = re.split(r"(?:\s*,\s*|\s+)", raiz.get("viewBox", "").strip())
    exigir(len(caja) == 4 and all(re.fullmatch(NUMERO, n) for n in caja), "viewBox inválido")
    x, y, ancho, alto = map(float, caja)
    exigir(all(map(math.isfinite, (x, y, ancho, alto))) and ancho > 0 and alto > 0,
           "viewBox sin área positiva y finita")
    if escena:
        exigir((x, y, ancho, alto) == (0, 0, 360, 200), "la escena necesita viewBox 0 0 360 200")
    ids, refs = set(), set()
    for nodo in raiz.iter():
        tag = nodo.tag[len(SVG):] if nodo.tag.startswith(SVG) else nodo.tag
        exigir(tag in ELEMENTOS, "elemento no permitido: " + tag)
        exigir(not (nodo.text or "").strip() and not (nodo.tail or "").strip(),
               "el gráfico contiene texto")
        for clave, valor in nodo.attrib.items():
            exigir(not clave.startswith("{") or clave == XLINK, "atributo con espacio de nombres ajeno")
            exigir(not clave.lower().startswith("on"), "manejador de evento")
            if clave == "id":
                exigir(valor not in ids, "identificador repetido")
                ids.add(valor)
            if clave in ("href", XLINK):
                exigir(REF.fullmatch(valor), "solo se permiten enlaces locales #id")
                refs.add(valor[1:])
            refs.update(m.group(2)[1:] for m in URL_LOCAL.finditer(valor))
            resto = URL_LOCAL.sub("", valor)
            compacto = "".join(resto.lower().split())
            exigir(not any(t in compacto for t in ("url(", "javascript", "data:", "file:",
                    "://", "//", "@", "expression(", "/*", "\\", "var(")), "referencia o código no permitido")
            exigir(":" not in resto or clave == "style", "protocolo externo")
            if clave == "style":
                for regla in filter(str.strip, resto.split(";")):
                    prop, separador, contenido = regla.partition(":")
                    exigir(separador and ":" not in contenido and re.fullmatch(
                        r"(?:fill|stroke|stop|clip|mask|opacity|color|display)(?:-[a-z]+)*",
                        prop.strip()), "estilo no permitido")
    exigir(refs <= ids, "referencia interna inexistente")


def verificar_catalogo(base, nombre, fuentes):
    carpeta = base / "Assets.xcassets" / (nombre + ".imageset")
    archivo = nombre + ".svg"
    verificar_svg((carpeta / archivo).read_bytes(), nombre in ESCENAS)
    ficha = json.loads((carpeta / "Contents.json").read_text(encoding="utf-8"))
    filas = ficha.get("images") if isinstance(ficha, dict) else None
    exigir(isinstance(filas, list) and all(isinstance(f, dict) for f in filas),
           "falta la lista images en Contents.json")
    rutas = [f["filename"] for f in filas if "filename" in f]
    exigir(rutas and all(v == archivo for v in rutas), "Contents.json debe apuntar a " + archivo)
    exigir(nombre in fuentes, "falta el nombre literal en Marco/*.swift")


def tokens_swift(texto):
    """Distingue identificadores de literales y omite comentarios Swift anidados."""
    token = re.compile(r'//[^\n]*|/\*|#*(?:"""|")|[^\W\d]\w*|[.():{},]')
    i = 0
    while True:
        m = token.search(texto, i)
        if not m:
            return
        t, i = m.group(), m.end()
        if t.startswith("//"):
            continue
        if t == "/*":
            nivel = 1
            for marca in re.compile(r"/\*|\*/").finditer(texto, i):
                nivel += 1 if marca.group() == "/*" else -1
                if not nivel:
                    i = marca.end()
                    break
            exigir(nivel == 0, "comentario incompleto")
        elif t.endswith('"'):
            fin = t[::-1]
            inicio = i
            while i < len(texto) and not texto.startswith(fin, i):
                i += 2 if texto[i] == "\\" and t[0] != "#" else 1
            exigir(i < len(texto), "literal incompleto")
            yield True, texto[inicio:i]
            i += len(fin)
        else:
            yield False, t


def verificar_swift(texto):
    literales, codigo = set(), []
    for literal, valor in tokens_swift(texto):
        if literal:
            literales.add(valor)
            exigir(not re.search(r"(?i)\bwhatsapp\b|\bwa\.me/", valor), "referencia a WhatsApp")
            exigir(valor not in {"importar-chat", "quitar-chat"}, "acceso al chat")
        else:
            # Se cotejan palabras de identificador, no subcadenas como «fechaTipo».
            normal = re.sub(r"(?<=[A-Z])(?=[A-Z][a-z])", "_", valor)
            partes = re.sub(r"(?<=[a-záéíóúñ])(?=[A-ZÁÉÍÓÚÑ])", "_", normal).casefold()
            palabras = set(partes.split("_"))
            exigir("whatsapp" not in palabras and "_whats_app_" not in "_" + partes + "_",
                   "referencia a WhatsApp")
            exigir(not palabras.intersection({"chat", "chats", "conversacion", "conversación",
                                              "conversaciones"}) or partes.startswith("chat_gpt"),
                   "modelo o acceso de conversación")
            codigo.append(valor)
    # Limitar el análisis a los argumentos de la llamada, sin confundir un
    # selector de fotos con una mención de texto en otra parte de la vista.
    for i, t in enumerate(codigo):
        if t not in {"fileImporter", "UIDocumentPickerViewController"} or codigo[i+1:i+2] != ["("]:
            continue
        nivel = 0
        for arg in codigo[i+1:]:
            if arg == "(":
                nivel += 1
            elif arg == ")":
                nivel -= 1
                if nivel == 0:
                    break
            exigir(arg not in {"plainText", "utf8PlainText", "utf16PlainText", "text", "zip"},
                   "importador de archivos de texto o exportaciones de conversación")
    return literales


def main():
    base = Path("Marco")
    errores = []
    try:
        fuentes = set()
        for fichero in sorted(base.rglob("*.swift")):
            try:
                fuentes.update(verificar_swift(fichero.read_text(encoding="utf-8")))
            except ValueError as error:
                errores.append(f"{fichero.name}: {error}")
    except (OSError, UnicodeError) as error:
        print("No se pudieron leer las fuentes Swift:", error, file=sys.stderr)
        return 1
    for nombre in NOMBRES:
        try:
            verificar_catalogo(base, nombre, fuentes)
        except (OSError, ValueError, XML.ParseError) as error:
            errores.append(f"{nombre}: {error}")
    if errores:
        print("\n".join(errores), file=sys.stderr)
        return 1
    print("OK · 11 gráficos SVG, catálogo, referencias Swift y privacidad")
    return 0


if __name__ == "__main__":
    sys.exit(main())
