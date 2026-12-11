#!/usr/bin/env bash
set -euo pipefail

MOUNT_POINT="\${LM_MOUNT_POINT:-/mnt/lvm-manager}"
VG="\${LM_VG_NAME:-vg_lvm_manager}"
LV="\${LM_LV_NAME:-lv_data}"
THRESHOLD="\${LM_THRESHOLD_PERCENT:-90}"
STEP="\${LM_EXTENSION_GB:-1}"
MAX_GB="\${LM_MAX_LV_GB:-20}"
INTERVAL="\${LM_MONITOR_INTERVAL:-5}"
ALLOW="\${ALLOW_LV_EXTEND:-NO}"

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }

for command in df vgs lvs lvextend mountpoint findmnt readlink awk sleep date; do
    command -v "$command" >/dev/null 2>&1 || {
        printf 'Commande absente : %s\n' "$command" >&2
        exit 1
    }
done

[[ "$THRESHOLD" =~ ^([1-9]?[0-9]|100)$ &&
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

if [[ "$ALLOW" == "YES" ]]; then
    if (( EUID != 0 )); then
        echo "Le mode actif exige les privilèges administrateur." >&2
        exit 1
    fi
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
    if [[ "$used" =~ ^[0-9]+$ ]] && (( used >= THRESHOLD )); then
        free="$(vgs --noheadings --units g --nosuffix -o vg_free "$VG" 2>/dev/null |
            awk 'NR==1 {print int($1)}' || true)"
        current="$(lvs --noheadings --units g --nosuffix -o lv_size "$VG/$LV" 2>/dev/null |
            awk 'NR==1 {print int($1)}' || true)"

        if [[ "$free" =~ ^[0-9]+$ && "$current" =~ ^[0-9]+$ ]]; then
            remaining=$((MAX_GB - current))
            addition="$STEP"
            (( addition > free )) && addition="$free"
            (( addition > remaining )) && addition="$remaining"

            if (( addition > 0 )); then
                if [[ "$ALLOW" == "YES" ]]; then
                    log "Demande d'extension de +\${addition}G pour $VG/$LV."
                    lvextend -r -L "+\${addition}G" "$VG/$LV"
                    df -h "$MOUNT_POINT"
                else
                    log "Simulation : lvextend -r -L +\${addition}G $VG/$LV"
                fi
            else
                log "Aucune extension possible (plafond LV ou espace VG)."
            fi
        else
            log "Lecture des tailles VG/LV impossible; vérifier la configuration."
        fi
    fi

    sleep "$INTERVAL"
done
