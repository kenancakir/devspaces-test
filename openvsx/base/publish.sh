#!/bin/bash
# Veröffentlicht alle Extensions aus extensions.txt, die in der Registry noch
# fehlen. Läuft als Job im Open-VSX-Server-Image (enthält ovsx und wget).
# Idempotent: bereits vorhandene Versionen werden übersprungen.
set -uo pipefail

REG="${OVSX_REGISTRY_URL%/}"
LIST="${EXTENSIONS_FILE:-/config/extensions.txt}"
failed=0

while IFS= read -r line || [ -n "$line" ]; do
  url="${line%%#*}"                       # Kommentare entfernen
  url="$(echo "$url" | xargs)"            # Leerzeichen entfernen
  [ -z "$url" ] && continue

  if [[ "$url" == */api/*/file/* ]]; then
    path="${url#*/api/}"                  # publisher/name/[plattform/]version/file/x.vsix
    publisher="${path%%/*}"
    rest="${path#*/}"
    name="${rest%%/*}"
    rest="${rest#*/}"
    ver_part="${rest%%/file/*}"           # version oder plattform/version
    display="$publisher.$name $ver_part"
    if wget -q --spider "$REG/api/$publisher/$name/$ver_part"; then
      echo "vorhanden:      $display"
      continue
    fi
  else
    # Unbekanntes URL-Format: Namespace aus dem Dateinamen ableiten,
    # "schon vorhanden" kann nicht geprüft werden.
    publisher="$(basename "$url" | cut -d. -f1)"
    display="$(basename "$url")"
  fi

  file="/tmp/$(basename "$url")"
  echo "lade:           $url"
  if ! wget -q -O "$file" "$url"; then
    echo "FEHLER Download: $url"
    failed=1
    continue
  fi
  ovsx create-namespace "$publisher" >/dev/null 2>&1 || true
  if ovsx publish "$file"; then
    echo "veröffentlicht: $display"
  else
    echo "FEHLER publish: $url"
    failed=1
  fi
  rm -f "$file"
done < "$LIST"

exit "$failed"
