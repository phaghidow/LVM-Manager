#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C

# Cible configurable : par défaut, le LV du laboratoire LVM-Manager.
VG="${LM_VG_NAME:-vg_lvm_manager}"
LV="${LM_LV_NAME:-lv_data}"
MNT="${LM_MOUNT_POINT:-/mnt/lvm-manager}"
THRESHOLD="${THRESHOLD:-90}"
STEP="${STEP:-128}"          # MiB proposés par extension
INTERVAL="${INTERVAL:-3}"
ALLOW="${ALLOW_LV_EXTEND:-NO}"
PIDFILE="${PIDFILE:-/tmp/lv_monitor.pid}"

log() { printf '[%(%T)T] %s\n' -1 "$*"; }
die() { log "[FATAL] $*"; exit 1; }

[[ $EUID -eq 0 ]] || die "Lancer avec sudo."
[[ "$THRESHOLD" =~ ^([1-9]|[1-9][0-9]|100)$ ]] || die "THRESHOLD invalide (1-100)."
[[ "$STEP" =~ ^[1-9][0-9]*$ && "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || die "STEP ou INTERVAL invalide."

for cmd in df lvs vgs lvextend mountpoint findmnt readlink awk sleep; do
    command -v "$cmd" >/dev/null 2>&1 || die "Commande absente : $cmd"
done

mountpoint -q "$MNT" || die "$MNT n'est pas un point de montage."
src="$(findmnt -n -o SOURCE --target "$MNT" 2>/dev/null || true)"
actual="$(readlink -f "$src" 2>/dev/null || true)"
wanted="$(readlink -f "/dev/$VG/$LV" 2>/dev/null || true)"
[[ -n "$wanted" && "$actual" == "$wanted" ]] || die "Montage inattendu sur $MNT (attendu $VG/$LV)."

if [[ -e "$PIDFILE" ]]; then
    old="$(cat "$PIDFILE" 2>/dev/null || true)"
    [[ ! "$old" =~ ^[0-9]+$ ]] || ! kill -0 "$old" 2>/dev/null || die "Moniteur déjà actif (PID $old)."
    rm -f "$PIDFILE"
fi
echo "$$" > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT
trap 'exit 0' INT TERM HUP

if [[ "$ALLOW" == YES ]]; then
    log "[MODE ACTIF] lvextend autorisé après validations."
else
    log "[MODE SIMULATION] aucune modification du stockage."
fi
log "Cible : $VG/$LV sur $MNT | seuil=$THRESHOLD% | pas=+$STEP MiB | intervalle=$INTERVAL s"

while true; do
    read -r fs total used available percent mountpoint_path < <(df -P -m "$MNT" | awk 'NR==2 {print $1, $2, $3, $4, $5, $6}')
    percent="${percent%%%}"
    lv_size="$(lvs --noheadings --units m --nosuffix -o lv_size "$VG/$LV" | awk 'NF {printf "%.0f", $1; exit}')"
    vg_free="$(vgs --noheadings --units m --nosuffix -o vg_free "$VG" | awk 'NF {printf "%.0f", $1; exit}')"
    log "[MESURE] $VG/$LV | utilisation=${percent}% | FS libres=${available}MiB | LV=${lv_size:-?}MiB | VG libres=${vg_free:-?}MiB"

    if [[ "$percent" =~ ^[0-9]+$ ]] && (( percent >= THRESHOLD )); then
        if (( ${vg_free:-0} >= STEP )); then
            if [[ "$ALLOW" == YES ]]; then
                log "[ACTION] Seuil atteint : extension de +$STEP MiB."
                if lvextend -r -L "+${STEP}M" "/dev/$VG/$LV"; then
                    log "[OK] Extension terminée."
                else
                    log "[ECHEC] lvextend a échoué ; surveillance poursuivie."
                fi
            else
                log "[SIMULATION] Seuil atteint : lvextend -r -L +${STEP}M /dev/$VG/$LV"
            fi
        else
            log "[ALERTE] Espace libre insuffisant dans $VG pour un pas de $STEP MiB."
        fi
    fi
    sleep "$INTERVAL"
done
