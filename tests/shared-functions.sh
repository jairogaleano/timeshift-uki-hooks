#!/bin/bash
# Guarda de coherencia de las funciones compartidas entre los dos hooks.
#
# Los hooks NO comparten codigo a proposito: cada uno debe poder ejecutarse solo
# desde un chroot (ver ARCHITECTURE.md), asi que log(), load_conf(),
# normalize_bool(), own_uki_kver(), is_valid_boot_partition() e
# is_boot_partition_dir() estan duplicadas. Eso es correcto, pero la duplicacion
# ya ha costado bugs en los que una copia se arreglaba y la otra no.
#
# Este test es la guarda mecanica contra esa deriva: si una copia cambia y la
# otra no, el CI falla aqui en vez de fallar en un arranque.
#
# La UNICA diferencia admitida es la etiqueta de log() ([UKI Backup Hook] frente
# a [UKI Restore Hook]), que es semantica. Se comprueba normalizandola, no
# ignorando la funcion.
#
# Uso: ./tests/shared-functions.sh
set -euo pipefail
DIR="$(cd "$(dirname "$0")/.." && pwd)"
BACKUP_HOOK="$DIR/hooks.d/backup/90-backup-uki"
RESTORE_HOOK="$DIR/hooks.d/restore/90-restore-uki"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ok   $1"; }
bad() { fail=$((fail+1)); echo "  FAIL $1"; }

# Funciones que deben ser identicas byte a byte en los dos hooks.
STRICT=(load_conf normalize_bool own_uki_kver is_valid_boot_partition is_boot_partition_dir)
# Funciones con una diferencia admitida, siempre y cuando sea solo esa.
LABELED=(log)

# extract <hook> <funcion> -> cuerpo completo, desde "fn() {" hasta la llave final
extract() {
  local hook="$1" fn="$2" out
  out="$(sed -n "/^${fn}() {/,/^}/p" "$hook")"
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

# all_functions <hook> -> nombre de cada funcion definida en el hook
all_functions() {
  sed -n 's/^\([a-z_][a-z_0-9]*\)() {.*/\1/p' "$1" | sort -u
}

# Normaliza la etiqueta del hook en las dos lineas de log().
label() { sed -E 's/\[UKI (Backup|Restore) Hook\]/[UKI <HOOK> Hook]/g'; }

# compare <funcion> [filtro] -> compara la funcion entre los dos hooks
compare() {
  local fn="$1" filter="${2:-cat}"
  if ! extract "$BACKUP_HOOK" "$fn" > "$T/b.raw"; then
    bad "$fn: no encontrada en 90-backup-uki"
    return
  fi
  if ! extract "$RESTORE_HOOK" "$fn" > "$T/r.raw"; then
    bad "$fn: no encontrada en 90-restore-uki"
    return
  fi
  "$filter" < "$T/b.raw" > "$T/b"
  "$filter" < "$T/r.raw" > "$T/r"
  if diff -u --label "90-backup-uki/$fn" --label "90-restore-uki/$fn" \
       "$T/b" "$T/r" > "$T/d"; then
    ok "$fn ($(wc -l < "$T/b") lineas)"
  else
    bad "$fn: diverge entre los dos hooks"
    sed 's/^/         /' "$T/d"
  fi
}

echo "=== Funciones compartidas (igualdad byte a byte) ==="
for fn in "${STRICT[@]}"; do
  compare "$fn"
done

echo
echo "=== log(): unica diferencia admitida, la etiqueta del hook ==="
compare log label

echo
echo "=== Ninguna otra funcion esta duplicada ==="
all_functions "$BACKUP_HOOK"  > "$T/fb"
all_functions "$RESTORE_HOOK" > "$T/fr"
comm -12 "$T/fb" "$T/fr" > "$T/common"
printf '%s\n' "${STRICT[@]}" "${LABELED[@]}" | sort -u > "$T/declared"
if diff -u --label "declaradas en tests/shared-functions.sh" \
     --label "duplicadas de hecho" "$T/declared" "$T/common" > "$T/d"; then
  ok "las $(wc -l < "$T/common") funciones comunes estan declaradas"
else
  bad "hay funciones duplicadas que este test no declara"
  sed 's/^/         /' "$T/d"
fi

echo
echo "=== Auto-comprobacion del comparador ==="
# Un test de igualdad que no sabe fallar no es cobertura: se inyecta una linea
# dentro de normalize_bool() de una copia y se exige que el comparador lo note.
cp "$BACKUP_HOOK" "$T/mutado"
sed -i '/^normalize_bool() {/a\    : # mutacion inyectada' "$T/mutado"
extract "$BACKUP_HOOK" normalize_bool > "$T/o"
extract "$T/mutado"    normalize_bool > "$T/m"
if diff -q "$T/o" "$T/m" > /dev/null 2>&1; then
  bad "el comparador NO detecta una divergencia inyectada"
else
  ok "el comparador detecta una divergencia inyectada"
fi

echo
if [ "$fail" -eq 0 ]; then
  echo "OK: $pass/$((pass+fail)) casos"
else
  echo "FALLOS: $fail de $((pass+fail))"
  exit 1
fi
