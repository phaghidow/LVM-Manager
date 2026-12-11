#!/usr/bin/env bash
# Compile et lance le générateur C + le moniteur LVM dans deux terminaux.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MOUNT_POINT="/mnt/lvm-manager"
VG="vg_lvm_manager"
LV="lv_data"
THRESHOLD="${LM_DEMO_THRESHOLD:-90}"
STEP="${LM_EXTENSION_GB:-1}"
MAX_GB="${LM_MAX_LV_GB:-20}"
INTERVAL="${LM_MONITOR_INTERVAL:-2}"
CREATE_RATE="${LM_CREATE_RATE:-110}"
DELETE_RATE="${LM_DELETE_RATE:-0.1}"
MAX_FILES="${LM_MAX_FILES:-100}"
FILE_MIN="${LM_FILE_MIN_MB:-90}"
FILE_MAX="${LM_FILE_MAX_MB:-100}"
PID_FILE="/tmp/lvm-manager-monitor.pid"
MONITOR_LOG="$ROOT/logs/monitor.log"

cleanup() {
    local pid=""
    if [[ -s "$PID_FILE" ]]; then
        pid="$(sudo cat "$PID_FILE" 2>/dev/null || true)"
    fi
    if [[ "$pid" =~ ^[0-9]+$ ]] &&
       sudo ps -p "$pid" -o args= 2>/dev/null | grep -Fq "$ROOT/scripts/monitor.sh"; then
        echo
        echo "[STOP] Arrêt du moniteur (PID $pid)..."
        sudo kill "$pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

fail() {
    echo "[ERREUR] $*" >&2
    exit 1
}

echo "============================================================"
echo "              LVM MANAGER - DEMONSTRATION"
echo "============================================================"
echo "[1/5] Vérification de l'environnement..."

for cmd in gcc make sudo findmnt mountpoint lvs vgs readlink; do
    command -v "$cmd" >/dev/null 2>&1 || fail "Commande absente : $cmd"
done

mountpoint -q "$MOUNT_POINT" || fail "$MOUNT_POINT n'est pas monté."
mounted_source="$(findmnt -n -o SOURCE --target "$MOUNT_POINT")"
expected_source="$(readlink -f "/dev/$VG/$LV" 2>/dev/null || true)"
actual_source="$(readlink -f "$mounted_source" 2>/dev/null || true)"

[[ -n "$expected_source" && -n "$actual_source" && "$actual_source" == "$expected_source" ]] ||
    fail "Sécurité : $MOUNT_POINT n'est pas monté depuis /dev/$VG/$LV."

# LVM metadata commands must explicitly run as root.
sudo lvs "$VG/$LV" >/dev/null 2>&1 || fail "Volume logique $VG/$LV introuvable (vérification sudo lvs)."
sudo vgs "$VG" >/dev/null 2>&1 || fail "Groupe de volumes $VG introuvable (vérification sudo vgs)."

[[ "$THRESHOLD" =~ ^([1-9]|[1-9][0-9]|100)$ ]] || fail "Seuil invalide (1 à 100)."
[[ "$STEP" =~ ^[1-9][0-9]*$ && "$MAX_GB" =~ ^[1-9][0-9]*$ ]] || fail "Paramètres d'extension invalides."
[[ "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || fail "Intervalle invalide."
[[ "$MAX_FILES" =~ ^[1-9][0-9]{0,2}$ ]] && (( MAX_FILES <= 100 )) || fail "LM_MAX_FILES doit être compris entre 1 et 100."
[[ "$FILE_MIN" =~ ^[0-9]+$ && "$FILE_MAX" =~ ^[0-9]+$ ]] &&
    (( FILE_MIN >= 10 && FILE_MAX <= 100 && FILE_MIN <= FILE_MAX )) ||
    fail "Tailles invalides : chaque taille doit rester entre 10 et 100 Mio."

echo "[2/5] Compilation automatique..."
make

echo "[3/5] Autorisation administrateur..."
sudo -v

if [[ -s "$PID_FILE" ]]; then
    old_pid="$(sudo cat "$PID_FILE" 2>/dev/null || true)"
    if [[ "$old_pid" =~ ^[0-9]+$ ]] && sudo kill -0 "$old_pid" 2>/dev/null; then
        fail "Un moniteur LVM Manager est déjà actif (PID $old_pid)."
    fi
    sudo rm -f "$PID_FILE"
fi

mkdir -p "$ROOT/logs"
: > "$MONITOR_LOG"
echo "[4/5] Démarrage du moniteur LVM (mode actif)..."
sudo env \
    LM_MOUNT_POINT="$MOUNT_POINT" \
    LM_VG_NAME="$VG" \
    LM_LV_NAME="$LV" \
    LM_THRESHOLD_PERCENT="$THRESHOLD" \
    LM_EXTENSION_GB="$STEP" \
    LM_MAX_LV_GB="$MAX_GB" \
    LM_MONITOR_INTERVAL="$INTERVAL" \
    LM_MONITOR_PID_FILE="$PID_FILE" \
    ALLOW_LV_EXTEND=YES \
    bash "$ROOT/scripts/monitor.sh" >> "$MONITOR_LOG" 2>&1 &

ready=0
for _ in {1..50}; do
    if [[ -s "$PID_FILE" ]]; then
        ready=1
        break
    fi
    sleep 0.1
done
(( ready == 1 )) || fail "Le moniteur n'a pas démarré. Consulte logs/monitor.log."

if command -v gnome-terminal >/dev/null 2>&1; then
    gnome-terminal --title="LVM Manager - Moniteur Bash" -- bash -lc 'cd "$1" && tail -n 30 -F logs/monitor.log' _ "$ROOT" >/dev/null 2>&1 &
elif command -v konsole >/dev/null 2>&1; then
    konsole --new-tab -p tabtitle="LVM Monitor" -e bash -lc 'cd "$1" && tail -n 30 -F logs/monitor.log' _ "$ROOT" >/dev/null 2>&1 &
elif command -v xterm >/dev/null 2>&1; then
    xterm -T "LVM Manager - Moniteur Bash" -e bash -lc 'cd "$1" && tail -n 30 -F logs/monitor.log' _ "$ROOT" >/dev/null 2>&1 &
else
    fail "Aucun terminal graphique trouvé (gnome-terminal, konsole ou xterm)."
fi

echo
echo "[5/5] Démarrage du générateur C dans ce terminal..."
echo "Seuil d'extension : $THRESHOLD%"
echo "Extension : +${STEP} Gio | plafond LV : ${MAX_GB} Gio"
echo "Fichiers : $FILE_MIN-$FILE_MAX Mio | maximum : $MAX_FILES"
echo "Rythmes Poisson : création $CREATE_RATE/min | suppression $DELETE_RATE/min"
echo "Surveillance : toutes les $INTERVAL s"
echo "Terminal 2 : moniteur Bash (occupation, décision et extension)."
echo "Arrêt : Ctrl+C dans ce terminal."
echo "============================================================"

LM_MOUNT_POINT="$MOUNT_POINT" \
LM_MAX_FILES="$MAX_FILES" \
LM_CREATE_RATE="$CREATE_RATE" \
LM_DELETE_RATE="$DELETE_RATE" \
LM_FILE_MIN_MB="$FILE_MIN" \
LM_FILE_MAX_MB="$FILE_MAX" \
    ./build/lvm-manager
