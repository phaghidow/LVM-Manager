#!/usr/bin/env bash
# Lanceur global : compilation, moniteur LVM actif et générateur C.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MOUNT_POINT="/mnt/lvm-manager"
VG="vg_lvm_manager"
LV="lv_data"
THRESHOLD="${LM_DEMO_THRESHOLD:-40}"
STEP="${LM_EXTENSION_GB:-1}"
MAX_GB="${LM_MAX_LV_GB:-20}"
INTERVAL="${LM_MONITOR_INTERVAL:-3}"
CREATE_RATE="${LM_CREATE_RATE:-12}"
DELETE_RATE="${LM_DELETE_RATE:-0.5}"
MAX_FILES="${LM_MAX_FILES:-100}"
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

echo "=================================================="
echo "             LVM MANAGER - DEMONSTRATION"
echo "=================================================="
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

lvs "$VG/$LV" >/dev/null 2>&1 || fail "Volume logique $VG/$LV introuvable."
vgs "$VG" >/dev/null 2>&1 || fail "Groupe de volumes $VG introuvable."

[[ "$THRESHOLD" =~ ^([1-9]|[1-9][0-9]|100)$ ]] || fail "Seuil de démonstration invalide."
[[ "$STEP" =~ ^[1-9][0-9]*$ && "$MAX_GB" =~ ^[1-9][0-9]*$ ]] || fail "Paramètres d'extension invalides."
[[ "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || fail "Intervalle invalide."
[[ "$MAX_FILES" =~ ^[1-9][0-9]{0,2}$ ]] && (( MAX_FILES <= 100 )) || fail "LM_MAX_FILES doit être compris entre 1 et 100."

echo "[2/5] Compilation automatique..."
make

echo "[3/5] Autorisation administrateur pour le moniteur..."
sudo -v

if [[ -s "$PID_FILE" ]]; then
    old_pid="$(sudo cat "$PID_FILE" 2>/dev/null || true)"
    if [[ "$old_pid" =~ ^[0-9]+$ ]] && sudo kill -0 "$old_pid" 2>/dev/null; then
        fail "Un moniteur LVM Manager est déjà actif (PID $old_pid)."
    fi
    sudo rm -f "$PID_FILE"
fi

mkdir -p "$ROOT/logs"
touch "$MONITOR_LOG"
echo "[4/5] Démarrage du moniteur LVM en mode actif..."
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
    gnome-terminal --title="LVM Manager - Moniteur" -- bash -lc 'cd "$1" && tail -n 20 -F logs/monitor.log' _ "$ROOT" >/dev/null 2>&1 &
elif command -v konsole >/dev/null 2>&1; then
    konsole --new-tab -p tabtitle="LVM Monitor" -e bash -lc 'cd "$1" && tail -n 20 -F logs/monitor.log' _ "$ROOT" >/dev/null 2>&1 &
elif command -v xterm >/dev/null 2>&1; then
    xterm -T "LVM Manager - Moniteur" -e bash -lc 'cd "$1" && tail -n 20 -F logs/monitor.log' _ "$ROOT" >/dev/null 2>&1 &
else
    fail "Aucun terminal graphique trouvé (gnome-terminal, konsole ou xterm)."
fi

echo
echo "[5/5] Démarrage du générateur C..."
echo "Montage : $MOUNT_POINT"
echo "Seuil de démonstration : $THRESHOLD% (seuil normal du moniteur : 90%)"
echo "Extension : +${STEP}G, plafond LV : ${MAX_GB}G"
echo "Fichiers : maximum $MAX_FILES | création : $CREATE_RATE/min | suppression : $DELETE_RATE/min"
echo "Le moniteur est visible dans le deuxième terminal."
echo "Arrêt : Ctrl+C dans ce terminal."
echo "=================================================="

LM_MOUNT_POINT="$MOUNT_POINT" \
LM_MAX_FILES="$MAX_FILES" \
LM_CREATE_RATE="$CREATE_RATE" \
LM_DELETE_RATE="$DELETE_RATE" \
    ./build/lvm-manager
