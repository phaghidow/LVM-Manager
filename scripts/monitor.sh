#!/usr/bin/env bash
set -euo pipefail

MOUNT_POINT="${LM_MOUNT_POINT:-/mnt/lvm-manager}"
VG="${LM_VG_NAME:-vg_lvm_manager}"
LV="${LM_LV_NAME:-lv_data}"
THRESHOLD="${LM_THRESHOLD_PERCENT:-90}"
STEP="${LM_EXTENSION_GB:-1}"
MAX_GB="${LM_MAX_LV_GB:-20}"
INTERVAL="${LM_MONITOR_INTERVAL:-5}"
ALLOW="${ALLOW_LV_EXTEND:-NO}"
GIB_BYTES=1073741824

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }

for command in df vgs lvs lvextend mountpoint findmnt readlink awk sleep date; do
    command -v "$command" >/dev/null 2>&1 || {
        printf 'Commande absente : %s\n' "$command" >&2
        exit 1
    }
done

[[ "$THRESHOLD" =~ ^([1-9]|[1-9][0-9]|100)$ &&
   "$STEP" =~ ^[1-9][0-9]*$ &&
   "$MAX_GB" =~ ^[1-9][0-9]*$ &&
   "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || {
    echo "Paramètre numérique invalide." >&2
    exit 1
}

[[ "$VG" =~ ^[A-Za-z0-9_.+-]+$ && "$LV" =~ ^[A-Za-z0-9_.+-]+$ ]] || {
    echo "Nom VG/LV invalide." >&2
    exit 1
}

if (( EUID != 0 )); then
    echo "Le moniteur doit être lancé avec sudo pour lire les métadonnées LVM." >&2
    exit 1
fi

# PID file : permet au lanceur global d'arrêter proprement le moniteur.
PID_FILE="${LM_MONITOR_PID_FILE:-/tmp/lvm-manager-monitor.pid}"
umask 077
if [[ -e "$PID_FILE" ]]; then
    old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
        echo "Un moniteur semble déjà actif (PID $old_pid)." >&2
        exit 1
    fi
    rm -f "$PID_FILE"
fi
printf '%s\n' "$BASHPID" > "$PID_FILE"
trap 'rm -f "$PID_FILE"' EXIT
trap 'exit 0' INT TERM HUP

STEP_BYTES=$((STEP * GIB_BYTES))
MAX_BYTES=$((MAX_GB * GIB_BYTES))

if [[ "$ALLOW" == "YES" ]]; then
    log "MODE ACTIF : une extension LVM pourra être demandée après vérification du montage."
else
    log "SIMULATION : aucune modification du stockage (ALLOW_LV_EXTEND=YES requis)."
fi

while true; do
    if ! mountpoint -q "$MOUNT_POINT"; then
        log "Point de montage absent ou non monté : $MOUNT_POINT"
        sleep "$INTERVAL"
        continue
    fi

    if [[ "$ALLOW" == "YES" ]]; then
        mounted_source="$(findmnt -n -o SOURCE --target "$MOUNT_POINT" 2>/dev/null || true)"
        expected_device="$(readlink -f "/dev/$VG/$LV" 2>/dev/null || true)"
        actual_device="$(readlink -f "$mounted_source" 2>/dev/null || true)"

        if [[ -z "$expected_device" || -z "$actual_device" ||
              "$actual_device" != "$expected_device" ]]; then
            log "Sécurité : $MOUNT_POINT n'est pas monté depuis /dev/$VG/$LV; aucune extension."
            sleep "$INTERVAL"
            continue
        fi
    fi

    used="$(df -P "$MOUNT_POINT" | awk 'NR==2 {gsub(/%/, "", $5); print $5}')"
    if [[ "$used" =~ ^[0-9]+$ ]]; then
        log "Occupation : ${used}% | Seuil de déclenchement : ${THRESHOLD}%."
    else
        log "Impossible de lire le pourcentage d'occupation de $MOUNT_POINT."
    fi

    if [[ "$used" =~ ^[0-9]+$ ]] && (( used >= THRESHOLD )); then
        free_bytes="$(vgs --noheadings --units b --nosuffix -o vg_free "$VG" 2>/dev/null |
            awk 'NF {print int($1); exit}' || true)"
        current_bytes="$(lvs --noheadings --units b --nosuffix -o lv_size "$VG/$LV" 2>/dev/null |
            awk 'NF {print int($1); exit}' || true)"

        if [[ "$free_bytes" =~ ^[0-9]+$ && "$current_bytes" =~ ^[0-9]+$ ]]; then
            remaining_bytes=$((MAX_BYTES - current_bytes))

            # N'ajouter que le pas complet si l'espace libre et le plafond le permettent.
            if (( free_bytes >= STEP_BYTES && remaining_bytes >= STEP_BYTES )); then
                if [[ "$ALLOW" == "YES" ]]; then
                    log "Demande d'extension de +${STEP}G pour $VG/$LV."
                    lvextend -r -L "+${STEP}G" "$VG/$LV"
                    df -h "$MOUNT_POINT"
                else
                    log "Simulation : lvextend -r -L +${STEP}G $VG/$LV"
                fi
            else
                log "Aucune extension possible avec un pas complet de ${STEP}G (espace VG insuffisant ou plafond de ${MAX_GB}G atteint)."
            fi
        else
            log "Lecture des tailles VG/LV impossible; vérifier les noms et les droits LVM."
        fi
    fi

    sleep "$INTERVAL"
done
