#!/usr/bin/env bash
# Compila la plantilla y comprueba lo que la salida de la compilación no dice.
# Uso, desde cualquier carpeta:
#
#     bash tools/comprobar.sh                # sólo comprueba
#     bash tools/comprobar.sh destino.pdf    # y, si todo está bien, deja allí el PDF
#
# Sale con 0 si todo está bien y con 1 si falla algo, y dice qué. El PDF que
# comprueba es el que se publica: PDF/A-2b y retocado con tools/polish.py.
#
# Es para quien mantiene la plantilla: comprueba la plantilla tal como se
# publica, con el capítulo de demostración y los textos de ejemplo. Con un TFG
# de verdad dentro, las páginas y los textos ya no son estos, y falla.
#
# Por qué cada comprobación: Typst sale con 0 y sin avisos aunque cambie una
# tipografía por otra o aunque un carácter no se llegue a dibujar, y una
# sección que se genera (un índice, el glosario, la bibliografía) puede
# quedarse vacía sin que nada falle. Por eso, además de la salida y los
# avisos, se miran las páginas, las tipografías exactas del PDF y, de cada
# sección, un texto que sólo existe si se generó. Buscar un símbolo en el
# texto del PDF no demuestra que se haya dibujado; lo que lo demuestra es que
# las tipografías sean exactamente las esperadas.
#
# Después del retoque se leen de vuelta los metadatos Template.*, el panel de
# marcadores y la declaración PDF/A, con pypdf: una biblioteca distinta de la
# que los escribe (PyMuPDF), para no fiarse de quien escribió. **Lo de PDF/A
# comprueba que la declaración sobrevive al retoque, no que el PDF sea
# conforme**: un PDF puede declararse PDF/A-2b y no serlo. Validarlo de verdad
# es cosa de veraPDF.
#
# Necesita typst, poppler-utils (pdffonts, pdfinfo, pdftotext), pipx y
# python3-pypdf.

set -uo pipefail

# =====================================================================
#  Lo que cambia entre la versión española y la inglesa
# =====================================================================

# Las páginas del PDF de la plantilla.
PAGINAS=49

# Cada sección que se genera, con un texto que sólo aparece si se generó. Son
# expresiones regulares extendidas (grep -E) sobre el texto del PDF en una
# sola línea. «( \.){3}» son los puntos de relleno de una entrada de índice.
SECCIONES=(
  "Índice general|Sublistas enumeradas( \.){3}"
  "Índice de figuras|Figura 1 Logo del GUL en formato ráster \(PNG\)( \.){3}"
  "Índice de tablas|Tabla 1 Tabla de ejemplo( \.){3}"
  "Resumen|Palabras clave: Palabra clave 1"
  "Abstract|Keywords: Keyword 1"
  "Acrónimos|GUL: Grupo de Usuarios de Linux \(véase el glosario\)"
  "Glosario|Asociación de estudiantes con inquietudes en torno a los ordenadores"
  "Bibliografía|Applications of ontologies in knowledge representation of human perception"
  "Declaración de uso de IAG|Declaración de uso de Inteligencia Artificial Generativa \(IAG\)"
)

# Los mensajes.
T_BIEN="bien"
T_MAL="MAL"
T_FALTA="Falta la orden %s. typst se instala desde https://github.com/typst/typst; pdffonts, pdfinfo y pdftotext son de poppler-utils; pipx es el paquete pipx."
T_FALTA_PYPDF="Falta pypdf para Python 3: es el paquete python3-pypdf."
T_VERSION="%s (la plantilla está comprobada con Typst %s)"
T_SALIDA="typst compile salió con %s"
T_AVISOS_NO="sin avisos"
T_AVISOS_SI="typst avisó:"
T_SIN_PDF="No hay PDF: no se puede comprobar nada más."
T_POLISH_SI="tools/polish.py retocó el PDF"
T_POLISH_NO="tools/polish.py falló:"
T_REPRO_SI="dos compilaciones dan el mismo PDF, byte a byte"
T_REPRO_NO="dos compilaciones dan PDF distintos"
T_PAGINAS="%s páginas, esperadas %s"
T_TIPOS_SI="las tipografías son exactamente las esperadas: %s"
T_TIPOS_NO="las tipografías no son las esperadas. Esperadas: %s. En el PDF: %s"
T_INCRUSTADAS_SI="todas las tipografías van incrustadas"
T_INCRUSTADAS_NO="sin incrustar: %s"
T_SECCION_SI="%s: está"
T_SECCION_NO="%s: falta (no aparece «%s»)"
T_META_SI="%s: «%s»"
T_META_NO="%s: vale «%s», y se esperaba «%s», el de tools/template_info.json"
T_PANEL_SI="abre con el panel de marcadores (PageMode %s)"
T_PANEL_NO="no abre con el panel de marcadores (PageMode %s, se esperaba /UseOutlines)"
T_MARCADORES_SI="%s marcadores, ninguno con la numeración delante"
T_MARCADORES_VACIO="el árbol de marcadores está vacío"
T_MARCADORES_NUM="%s marcadores llevan la numeración delante"
T_PDFA_SI="declara PDF/A-%s%s después del retoque (la declaración, no la conformidad)"
T_PDFA_NO="no declara PDF/A-2b después del retoque: part «%s», conformance «%s»"
T_GUARDADO="PDF comprobado, en %s"
T_NO_GUARDADO="Con fallos, el PDF no se guarda."
T_TODO_BIEN="Todo bien."
T_FALLOS="Comprobaciones fallidas: %s."

# =====================================================================
#  De aquí abajo, igual en las dos versiones
# =====================================================================

# La versión de Typst con la que se fijaron PAGINAS y las tipografías.
TYPST_PROBADA="0.15.1"

# Las tipografías que tiene que haber en el PDF, como las nombra pdffonts,
# sin el prefijo del subconjunto (ABCDEF+) ni el sufijo -Identity-H.
TIPOGRAFIAS=(
  NewCMMath-Book
  OpenMojiColor
  TeXGyreCursor-Regular
  TeXGyreHeros-Bold
  TeXGyreHeros-BoldItalic
  TeXGyreHeros-Italic
  TeXGyreHeros-Regular
)

# Sólo las tipografías de fonts/: ni las del sistema ni las que Typst lleva
# dentro, para que un respaldo no pueda colarse en silencio.
OPCIONES=(--font-path fonts --ignore-system-fonts --ignore-embedded-fonts)

# PDF/A-2b, como se publica. Typst aplica sus reglas de PDF/A al exportar.
ESTANDAR=(--pdf-standard a-2b)

# Una fecha fija, para que dos compilaciones den el mismo PDF.
export SOURCE_DATE_EPOCH=1764547200

# La ruta de destino, si la hay, se resuelve antes de cambiar de carpeta.
destino="${1:-}"
[ -n "$destino" ] && destino="$(realpath -m "$destino")"

cd "$(dirname "$0")/.." || exit 1

if [ -t 1 ]; then ROJO=$'\e[31m'; VERDE=$'\e[32m'; FIN=$'\e[0m'; else ROJO=""; VERDE=""; FIN=""; fi
fallos=0
mal()  { echo "${ROJO}${T_MAL}:${FIN} $*"; fallos=$((fallos + 1)); }
bien() { echo "${VERDE}${T_BIEN}:${FIN} $*"; }

for orden in typst pdffonts pdfinfo pdftotext cmp pipx python3; do
  command -v "$orden" >/dev/null 2>&1 || { printf "$T_FALTA\n" "$orden"; exit 1; }
done
python3 -I -c 'import pypdf' 2>/dev/null || { echo "$T_FALTA_PYPDF"; exit 1; }
printf "$T_VERSION\n" "$(typst --version)" "$TYPST_PROBADA"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pdf="$tmp/main.pdf"

# 1. La salida y los avisos. Un aviso es un fallo.
avisos="$(typst compile "${OPCIONES[@]}" "${ESTANDAR[@]}" main.typ "$pdf" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && bien "$(printf "$T_SALIDA" "$rc")" || mal "$(printf "$T_SALIDA" "$rc")"
[ -z "$avisos" ] && bien "$T_AVISOS_NO" || { mal "$T_AVISOS_SI"; echo "$avisos"; }
[ -f "$pdf" ] || { mal "$T_SIN_PDF"; printf "$T_FALLOS\n" "$fallos"; exit 1; }

# 2. El retoque: marcadores, panel y metadatos Template.*.
salida_polish="$(pipx run --path tools/polish.py "$pdf" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && bien "$T_POLISH_SI" || { mal "$T_POLISH_NO"; echo "$salida_polish"; }

# 3. La reproducibilidad: otra compilación con su retoque, el mismo PDF.
typst compile "${OPCIONES[@]}" "${ESTANDAR[@]}" main.typ "$tmp/otra.pdf" >/dev/null 2>&1
pipx run --path tools/polish.py "$tmp/otra.pdf" >/dev/null 2>&1
cmp -s "$pdf" "$tmp/otra.pdf" && bien "$T_REPRO_SI" || mal "$T_REPRO_NO"

# 4. Las páginas.
paginas="$(pdfinfo "$pdf" 2>/dev/null | awk '/^Pages:/ {print $2}')"
[ "$paginas" = "$PAGINAS" ] && bien "$(printf "$T_PAGINAS" "$paginas" "$PAGINAS")" \
  || mal "$(printf "$T_PAGINAS" "${paginas:-?}" "$PAGINAS")"

# 5. Las tipografías: exactamente las esperadas, y todas incrustadas.
# pdffonts escribe en la salida de errores un aviso propio sobre los PDF de
# Typst («Suspects object is wrong type»), que no es nuestro: se descarta.
vistas="$(pdffonts "$pdf" 2>/dev/null | awk 'NR > 2 {print $1}' \
  | sed -E 's/^[A-Z]{6}\+//; s/-Identity-H$//' | sort -u | tr '\n' ' ')"
esperadas="$(printf '%s\n' "${TIPOGRAFIAS[@]}" | sort -u | tr '\n' ' ')"
[ "$vistas" = "$esperadas" ] && bien "$(printf "$T_TIPOS_SI" "$vistas")" \
  || mal "$(printf "$T_TIPOS_NO" "$esperadas" "$vistas")"
sin_incrustar="$(pdffonts "$pdf" 2>/dev/null | awk 'NR > 2 && $(NF-4) != "yes" {print $1}' | tr '\n' ' ')"
[ -z "$sin_incrustar" ] && bien "$T_INCRUSTADAS_SI" || mal "$(printf "$T_INCRUSTADAS_NO" "$sin_incrustar")"

# 6. Las secciones que se generan. El texto se pone en una sola línea y se le
# quitan los guiones de partición (U+00AD seguido de espacio).
texto="$(pdftotext "$pdf" - 2>/dev/null | tr '\n' ' ' | sed 's/\xc2\xad //g' | tr -s ' ')"
for s in "${SECCIONES[@]}"; do
  nombre="${s%%|*}"; patron="${s#*|}"
  grep -q -E "$patron" <<<"$texto" && bien "$(printf "$T_SECCION_SI" "$nombre")" \
    || mal "$(printf "$T_SECCION_NO" "$nombre" "$patron")"
done

# 7. Lo que escribe el retoque, leído de vuelta con pypdf: los metadatos
# Template.* contra tools/template_info.json, el panel de marcadores, los
# marcadores sin numeración, y la declaración PDF/A del XMP.
leido="$(python3 -I - "$pdf" tools/template_info.json <<'PY'
import json, re, sys
from pypdf import PdfReader

pdf = PdfReader(sys.argv[1])
info = pdf.trailer["/Info"].get_object() if "/Info" in pdf.trailer else {}
for clave, valor in json.load(open(sys.argv[2], encoding="utf-8")).items():
    if clave.startswith("_") or not str(valor):
        continue  # lo mismo que se salta polish.py
    print("meta", clave, str(info.get("/" + clave, "")), str(valor), sep="\x1f")

catalogo = pdf.trailer["/Root"].get_object()
print("panel", str(catalogo.get("/PageMode", "-")), sep="\x1f")

def titulos(arbol):
    for e in arbol:
        if isinstance(e, list):
            yield from titulos(e)
        else:
            yield e.title

todos = list(titulos(pdf.outline))
numerados = sum(1 for t in todos if re.match(r"\d+(\.\d+)*\s", t))
print("marcadores", len(todos), numerados, sep="\x1f")

xmp = ""
if "/Metadata" in catalogo:
    xmp = catalogo["/Metadata"].get_object().get_data().decode("utf-8", "replace")
def campo(nombre):
    m = re.search(r'pdfaid:%s(?:="|>)([^"<]*)' % nombre, xmp)
    return m.group(1) if m else "-"
print("pdfa", campo("part"), campo("conformance"), sep="\x1f")
PY
)" || mal "pypdf: $leido"
while IFS=$'\x1f' read -r tipo a b c; do
  case "$tipo" in
    meta) [ "$b" = "$c" ] && bien "$(printf "$T_META_SI" "$a" "$b")" || mal "$(printf "$T_META_NO" "$a" "$b" "$c")" ;;
    panel) [ "$a" = "/UseOutlines" ] && bien "$(printf "$T_PANEL_SI" "$a")" || mal "$(printf "$T_PANEL_NO" "$a")" ;;
    marcadores)
      if [ "$a" -eq 0 ]; then mal "$T_MARCADORES_VACIO"
      elif [ "$b" -ne 0 ]; then mal "$(printf "$T_MARCADORES_NUM" "$b")"
      else bien "$(printf "$T_MARCADORES_SI" "$a")"; fi ;;
    pdfa) [ "$a" = "2" ] && [ "$b" = "B" ] && bien "$(printf "$T_PDFA_SI" "$a" "$b")" || mal "$(printf "$T_PDFA_NO" "$a" "$b")" ;;
  esac
done <<<"$leido"

echo
if [ "$fallos" -eq 0 ]; then
  if [ -n "$destino" ]; then cp "$pdf" "$destino" && printf "$T_GUARDADO\n" "$destino"; fi
  echo "${VERDE}${T_TODO_BIEN}${FIN}"; exit 0
else
  [ -n "$destino" ] && echo "$T_NO_GUARDADO"
  echo "${ROJO}$(printf "$T_FALLOS" "$fallos")${FIN}"; exit 1
fi
