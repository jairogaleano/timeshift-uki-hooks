#!/bin/bash
# Test de normalizacion de los booleanos que llegan por ENTORNO (TSUKI_PRUNE_*).
#
# Cubre la regresion v3.11.8 (H1): al llamar a normalize_bool con la variable
# NO definida, el valor por defecto `${TSUKI_X:-}` es cadena vacia y se emitia
# un WARN "valor invalido" en cada ejecucion normal (sin variables de entorno).
# Tambien fija la semantica de H2: un valor invalido DESACTIVA (false) en los
# dos caminos (config y entorno), y sin valor se conserva lo que haya cargado
# el fichero de configuracion.
#
# Uso: ./tests/env-bools.sh
set -euo pipefail
DIR="$(cd "$(dirname "$0")/.." && pwd)"
BACKUP_HOOK="$DIR/hooks.d/backup/90-backup-uki"
RESTORE_HOOK="$DIR/hooks.d/restore/90-restore-uki"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

ME=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ok   $1"; }
bad() { fail=$((fail+1)); echo "  FAIL $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

mkdir -p "$T/esp/EFI/Linux" "$T/modules/2.0" "$T/backup" "$T/snap/@/etc/timeshift/uki-backup"
echo uki > "$T/backup/$ME-2.0.efi"
sha256sum "$T/backup/$ME-2.0.efi" | awk '{print $1}' > "$T/backup/$ME-2.0.efi.sha256"

# Entorno comun. Las TSUKI_PRUNE_* NO se definen aqui: cada caso las pasa o no.
COMMON=(
  TSUKI_UKI_DIR="$T/esp"
  TSUKI_BACKUP_DIR="$T/backup"
  TSUKI_MODULES_DIR="$T/modules"
  TSUKI_MACHINE_ID="$ME"
  TSUKI_LOG_FILE="$T/log"
  TSUKI_LOCK_FILE="$T/lock"
  TSUKI_CONF_FILE="$T/noexiste.conf"
  TS_SNAPSHOT_PATH="$T/snap"
)

# run <hook> [VAR=valor ...] -> deja la salida en $OUT y devuelve el rc del hook
# RC se usa desde los eval de check() ('[ "$RC" = "0" ]'), que shellcheck no ve.
RC=0
run() {
  local hook="$1"; shift
  set +e
  OUT="$(env "${COMMON[@]}" "$@" bash "$hook" 2>&1)"
  # shellcheck disable=SC2034  # lo consumen los eval de check()
  RC=$?
  set -e
}

warns_invalid() { printf '%s\n' "$OUT" | grep -q 'valor invalido'; }

echo "=== Normalizacion de TSUKI_PRUNE_* por entorno ==="

echo "[1] Sin variables de entorno no se emite WARN (backup)"
run "$BACKUP_HOOK"
check "backup: rc=0"                    '[ "$RC" = "0" ]'
check "backup: sin WARN de valor invalido" '! warns_invalid'

echo "[2] Sin variables de entorno no se emite WARN (restore)"
run "$RESTORE_HOOK"
check "restore: rc=0"                   '[ "$RC" = "0" ]'
check "restore: sin WARN de valor invalido" '! warns_invalid'

echo "[3] Variable vacia equivale a no definida (backup)"
run "$BACKUP_HOOK" TSUKI_PRUNE_OLD_UKIS= TSUKI_PRUNE_ESP_UKIS=
check "backup: sin WARN con valor vacio" '! warns_invalid'

echo "[4] Variable vacia equivale a no definida (restore)"
run "$RESTORE_HOOK" TSUKI_PRUNE_UKIS= TSUKI_PRUNE_OLD_UKIS= TSUKI_PRUNE_ESP_UKIS=
check "restore: sin WARN con valor vacio" '! warns_invalid'

echo "[5] Valor invalido avisa y desactiva (backup)"
run "$BACKUP_HOOK" TSUKI_PRUNE_OLD_UKIS=maybe
check "backup: avisa del valor invalido" 'warns_invalid'
check "backup: indica que se desactiva"  'printf "%s\n" "$OUT" | grep -q "se desactiva"'

echo "[6] Valor invalido avisa y desactiva (restore)"
run "$RESTORE_HOOK" TSUKI_PRUNE_UKIS=maybe
check "restore: avisa del valor invalido" 'warns_invalid'
check "restore: indica que se desactiva"  'printf "%s\n" "$OUT" | grep -q "se desactiva"'

echo "[7] Booleanos validos en mayusculas no avisan (backup)"
run "$BACKUP_HOOK" TSUKI_PRUNE_OLD_UKIS=TRUE TSUKI_PRUNE_ESP_UKIS=False
check "backup: TRUE/False aceptados sin WARN" '! warns_invalid'

echo "[8] Booleanos validos en mayusculas no avisan (restore)"
run "$RESTORE_HOOK" TSUKI_PRUNE_UKIS=TRUE TSUKI_PRUNE_OLD_UKIS=FALSE TSUKI_PRUNE_ESP_UKIS=True
check "restore: TRUE/FALSE/True aceptados sin WARN" '! warns_invalid'

echo
if [ "$fail" -eq 0 ]; then
  echo "OK: $pass/$((pass+fail)) casos"
else
  echo "FALLOS: $fail de $((pass+fail))"
  exit 1
fi
