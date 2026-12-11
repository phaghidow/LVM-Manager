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
        printf '[FATAL] Commande absente : %s\n' "$command" >&2
        exit 1
    }
done

[[ "$THRESHOLD" =~ ^([1-9]|[1-9][0-9]|100)$ &&
   "$STEP" =~ ^[1-9][0-9]*$ &&
   "$MAX_GB" =~ ^[1-9][0-9]*$ &&
   "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || {
    echo "[FATAL] Paramètre numérique invalide." >&2
    exit 1
}

[[ "$VG" =~ ^[A-Za-z0-9_.+-]+$ && "$LV" =~ ^[A-Za-z0-9_.+-]+$ ]] || {
    echo "[FATAL] Nom VG/LV invalide." >&2
    exit 1
}

if (( EUID != 0 )); then
    echo "[FATAL] Le moniteur doit être lancé avec sudo." >&2
    exit 1
fi

PID_FILE="${LM_MONITOR_PID_FILE:-/tmp/lvm-manager-monitor.pid}"
umask 077
if [[ -e "$PID_FILE" ]]; then
    old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    if [[ "$old_pid" =~ ^[0-9]+$ ]] && kill -0 "$old_pid" 2>/dev/null; then
        echo "[FATAL] Un moniteur semble déjà actif (PID $old_pid)." >&2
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
    log "MODE ACTIF : extension réelle autorisée après contrôle strict du montage."
else
    log "MODE SIMULATION : aucune modification LVM ne sera effectuée."
fi
log "Cible : $VG/$LV | seuil : $THRESHOLD% | pas : +$STEP Gio | plafond : $MAX_GB Gio"
log "Surveillance : toutes les $INTERVAL secondes | montage : $MOUNT_POINT"

while true; do
    if ! mountpoint -q "$MOUNT_POINT"; then
        log "[ATTENTION] Point de montage indisponible : $MOUNT_POINT"
        sleep "$INTERVAL"
        continue
    fi

    mounted_source="$(findmnt -n -o SOURCE --target "$MOUNT_POINT" 2>/dev/null || true)"
    expected_device="$(readlink -f "/dev/$VG/$LV" 2>/dev/null || true)"
    actual_device="$(readlink -f "$mounted_source" 2>/dev/null || true)"

    if [[ -z "$expected_device" || -z "$actual_device" ||
          "$actual_device" != "$expected_device" ]]; then
        log "[SECURITE] Montage différent de /dev/$VG/$LV : aucune extension."
        sleep "$INTERVAL"
        continue
    fi

    used="$(df -P "$MOUNT_POINT" | awk 'NR==2 {gsub(/%/, "", $5); print $5}')"
    current_human="$(lvs --noheadings --units g --nosuffix -o lv_size "$VG/$LV" 2>/dev/null | awk 'NF {printf "%.2f Gio", $1; exit}')"
    free_human="$(vgs --noheadings --units g --nosuffix -o vg_free "$VG" 2>/dev/null | awk 'NF {printf "%.2f Gio", $1; exit}')"

    if [[ "$used" =~ ^[0-9]+$ ]]; then
        log "[MESURE] Occupation : ${used}% | LV : ${current_human:-inconnu} | Libre VG : ${free_human:-inconnu} | Seuil : ${THRESHOLD}%"
    else
        log "[ERREUR] Lecture du taux d'occupation impossible."
        sleep "$INTERVAL"
        continue
    fi

    if (( used >= THRESHOLD )); then
        free_bytes="$(vgs --noheadings --units b --nosuffix -o vg_free "$VG" 2>/dev/null |
            awk 'NF {print int($1); exit}' || true)"
        current_bytes="$(lvs --noheadings --units b --nosuffix -o lv_size "$VG/$LV" 2>/dev/null |
            awk 'NF {print int($1); exit}' || true)"

        if [[ "$free_bytes" =~ ^[0-9]+$ && "$current_bytes" =~ ^[0-9]+$ ]]; then
            remaining_bytes=$((MAX_BYTES - current_bytes))

            if (( free_bytes >= STEP_BYTES && remaining_bytes >= STEP_BYTES )); then
                if [[ "$ALLOW" == "YES" ]]; then
                    log "[ALERTE] Seuil atteint : ${used}% >= ${THRESHOLD}%."
                    log "[ACTION] Demande lvextend -r : +${STEP} Gio sur $VG/$LV."
                    if lvextend -r -L "+${STEP}G" "$VG/$LV"; then
                        new_size="$(lvs --noheadings --units g --nosuffix -o lv_size "$VG/$LV" | awk 'NF {printf "%.2f Gio", $1; exit}')"
                        new_used="$(df -P "$MOUNT_POINT" | awk 'NR==2 {gsub(/%/, "", $5); print $5}')"
                        log "[SUCCES] Extension terminée. Nouvelle taille LV : $new_size."
                        log "[SUCCES] Nouvelle occupation après extension : ${new_used}%."
                        df -hT "$MOUNT_POINT" | while IFS= read -r line; do log "[DF] $line"; done
                    else
                        log "[ECHEC] lvextend a échoué. Vérifier les messages LVM ci-dessus."
                    fi
                else
                    log "[SIMULATION] Seuil atteint : lvextend -r -L +${STEP}G $VG/$LV"
                fi
            else
                log "[LIMITE] Extension impossible : espace VG insuffisant ou plafond de ${MAX_GB} Gio atteint."
            fi
        else
            log "[ERREUR] Impossible de lire les tailles du VG/LV."
        fi
    fi

    sleep "$INTERVAL"
done
