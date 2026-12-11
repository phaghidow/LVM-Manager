#!/usr/bin/env bash
# Compile and start the multi-volume C workload.
# Run scripts/monitor.sh separately in another terminal with sudo.
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

for mnt in /mnt/lv1 /mnt/lv2 /mnt/lv3; do
    mountpoint -q "$mnt" || { echo "[ERREUR] $mnt n'est pas monté." >&2; exit 1; }
done

echo "[1/2] Compilation..."
make
echo "[2/2] Générateur multi-volumes"
echo "Volumes : /mnt/lv1 /mnt/lv2 /mnt/lv3"
echo "Creator : taux moyen ${LM_CREATE_RATE:-18}/min | Deleter : ${LM_DELETE_RATE:-1}/min"
echo "Fichiers : ${LM_FILE_MIN_MB:-40}-${LM_FILE_MAX_MB:-60} Mio | maximum : ${LM_MAX_FILES:-100}"
echo "Le moniteur doit tourner séparément dans l'autre terminal."
echo "Ctrl+C pour arrêter."
exec env \
    LM_MOUNT_POINTS="${LM_MOUNT_POINTS:-/mnt/lv1:/mnt/lv2:/mnt/lv3}" \
    LM_CREATE_RATE="${LM_CREATE_RATE:-18}" \
    LM_DELETE_RATE="${LM_DELETE_RATE:-1}" \
    LM_FILE_MIN_MB="${LM_FILE_MIN_MB:-40}" \
    LM_FILE_MAX_MB="${LM_FILE_MAX_MB:-60}" \
    LM_MAX_FILES="${LM_MAX_FILES:-100}" \
    ./build/lvm-manager
