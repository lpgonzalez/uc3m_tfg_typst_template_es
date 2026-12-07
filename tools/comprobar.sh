#!/usr/bin/env bash
# Compila la plantilla y comprueba lo que la salida de la compilación no dice.
# Uso, desde cualquier carpeta:
#
#     bash tools/comprobar.sh
#
# Sale con 0 si todo está bien y con 1 si falla algo, y dice qué.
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
T_FALTA="Falta la orden %s. typst se instala desde https://github.com/typst/typst; pdffonts, pdfinfo y pdftotext son de poppler-utils."
T_VERSION="%s (la plantilla está comprobada con Typst %s)"
T_SALIDA="typst compile salió con %s"
T_AVISOS_NO="sin avisos"
T_AVISOS_SI="typst avisó:"
T_SIN_PDF="No hay PDF: no se puede comprobar nada más."
T_REPRO_SI="dos compilaciones dan el mismo PDF, byte a byte"
T_REPRO_NO="dos compilaciones dan PDF distintos"
T_PAGINAS="%s páginas, esperadas %s"
T_TIPOS_SI="las tipografías son exactamente las esperadas: %s"
T_TIPOS_NO="las tipografías no son las esperadas. Esperadas: %s. En el PDF: %s"
T_INCRUSTADAS_SI="todas las tipografías van incrustadas"
T_INCRUSTADAS_NO="sin incrustar: %s"
T_SECCION_SI="%s: está"
T_SECCION_NO="%s: falta (no aparece «%s»)"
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

# Una fecha fija, para que dos compilaciones den el mismo PDF.
export SOURCE_DATE_EPOCH=1764547200

cd "$(dirname "$0")/.." || exit 1

if [ -t 1 ]; then ROJO=$'\e[31m'; VERDE=$'\e[32m'; FIN=$'\e[0m'; else ROJO=""; VERDE=""; FIN=""; fi
fallos=0
mal()  { echo "${ROJO}${T_MAL}:${FIN} $*"; fallos=$((fallos + 1)); }
bien() { echo "${VERDE}${T_BIEN}:${FIN} $*"; }

for orden in typst pdffonts pdfinfo pdftotext cmp; do
  command -v "$orden" >/dev/null 2>&1 || { printf "$T_FALTA\n" "$orden"; exit 1; }
done
printf "$T_VERSION\n" "$(typst --version)" "$TYPST_PROBADA"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pdf="$tmp/main.pdf"

# 1. La salida y los avisos. Un aviso es un fallo.
avisos="$(typst compile "${OPCIONES[@]}" main.typ "$pdf" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && bien "$(printf "$T_SALIDA" "$rc")" || mal "$(printf "$T_SALIDA" "$rc")"
[ -z "$avisos" ] && bien "$T_AVISOS_NO" || { mal "$T_AVISOS_SI"; echo "$avisos"; }
[ -f "$pdf" ] || { mal "$T_SIN_PDF"; printf "$T_FALLOS\n" "$fallos"; exit 1; }

# 2. La reproducibilidad: otra compilación, el mismo PDF.
typst compile "${OPCIONES[@]}" main.typ "$tmp/otra.pdf" >/dev/null 2>&1
cmp -s "$pdf" "$tmp/otra.pdf" && bien "$T_REPRO_SI" || mal "$T_REPRO_NO"

# 3. Las páginas.
paginas="$(pdfinfo "$pdf" 2>/dev/null | awk '/^Pages:/ {print $2}')"
[ "$paginas" = "$PAGINAS" ] && bien "$(printf "$T_PAGINAS" "$paginas" "$PAGINAS")" \
  || mal "$(printf "$T_PAGINAS" "${paginas:-?}" "$PAGINAS")"

# 4. Las tipografías: exactamente las esperadas, y todas incrustadas.
# pdffonts escribe en la salida de errores un aviso propio sobre los PDF de
# Typst («Suspects object is wrong type»), que no es nuestro: se descarta.
vistas="$(pdffonts "$pdf" 2>/dev/null | awk 'NR > 2 {print $1}' \
  | sed -E 's/^[A-Z]{6}\+//; s/-Identity-H$//' | sort -u | tr '\n' ' ')"
esperadas="$(printf '%s\n' "${TIPOGRAFIAS[@]}" | sort -u | tr '\n' ' ')"
[ "$vistas" = "$esperadas" ] && bien "$(printf "$T_TIPOS_SI" "$vistas")" \
  || mal "$(printf "$T_TIPOS_NO" "$esperadas" "$vistas")"
sin_incrustar="$(pdffonts "$pdf" 2>/dev/null | awk 'NR > 2 && $(NF-4) != "yes" {print $1}' | tr '\n' ' ')"
[ -z "$sin_incrustar" ] && bien "$T_INCRUSTADAS_SI" || mal "$(printf "$T_INCRUSTADAS_NO" "$sin_incrustar")"

# 5. Las secciones que se generan. El texto se pone en una sola línea y se le
# quitan los guiones de partición (U+00AD seguido de espacio).
texto="$(pdftotext "$pdf" - 2>/dev/null | tr '\n' ' ' | sed 's/\xc2\xad //g' | tr -s ' ')"
for s in "${SECCIONES[@]}"; do
  nombre="${s%%|*}"; patron="${s#*|}"
  grep -q -E "$patron" <<<"$texto" && bien "$(printf "$T_SECCION_SI" "$nombre")" \
    || mal "$(printf "$T_SECCION_NO" "$nombre" "$patron")"
done

echo
if [ "$fallos" -eq 0 ]; then
  echo "${VERDE}${T_TODO_BIEN}${FIN}"; exit 0
else
  echo "${ROJO}$(printf "$T_FALLOS" "$fallos")${FIN}"; exit 1
fi
