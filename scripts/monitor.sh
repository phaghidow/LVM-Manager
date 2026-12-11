#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C

THRESHOLD="${THRESHOLD:-90}"
STEP="${STEP:-128}"          # MiB par extension
ROOM="${ROOM:-100}"          # MiB libres sur un autre FS pour différer
INTERVAL="${INTERVAL:-2}"
ALLOW="${ALLOW_LV_EXTEND:-NO}"
PIDFILE="${PIDFILE:-/tmp/lv_monitor.pid}"
TARGETS=("vg1:lv1:/mnt/lv1" "vg1:lv2:/mnt/lv2" "vg2:lv3:/mnt/lv3")

declare -A use avail lvsize vgfree said expected
MOUNTS=()
VGS=()

log() { printf '[%(%T)T] %s\n' -1 "$*"; }
die() { log "[FATAL] $*"; exit 1; }

[[ $EUID -eq 0 ]] || die "Lancer avec sudo."
[[ "$THRESHOLD" =~ ^([1-9]|[1-9][0-9]|100)$ ]] || die "THRESHOLD invalide."
[[ "$STEP" =~ ^[1-9][0-9]*$ && "$ROOM" =~ ^[0-9]+$ && "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || die "STEP, ROOM ou INTERVAL invalide."

for cmd in df lvs vgs lvextend mountpoint findmnt readlink awk sleep; do
    command -v "$cmd" >/dev/null 2>&1 || die "Commande absente : $cmd"
done

# Vérifie que chaque montage correspond au LV attendu avant toute surveillance.
for item in "${TARGETS[@]}"; do
    IFS=: read -r vg lv mnt <<< "$item"
    mountpoint -q "$mnt" || die "$mnt n'est pas monté."
    src="$(findmnt -n -o SOURCE --target "$mnt" 2>/dev/null || true)"
    actual="$(readlink -f "$src" 2>/dev/null || true)"
    wanted="$(readlink -f "/dev/$vg/$lv" 2>/dev/null || true)"
    [[ -n "$wanted" && "$actual" == "$wanted" ]] || die "Montage inattendu sur $mnt (attendu $vg/$lv)."
    MOUNTS+=("$mnt")
    expected["$mnt"]="$vg/$lv"
    if [[ ! " ${VGS[*]} " =~ " $vg " ]]; then VGS+=("$vg"); fi
done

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
log "Cibles : vg1/lv1, vg1/lv2, vg2/lv3 | seuil=$THRESHOLD% | pas=+$STEP MiB | ROOM=$ROOM MiB | intervalle=$INTERVAL s"

read_state() {
    local fs total used av pct mnt vg lv sz fr item
    use=(); avail=(); lvsize=(); vgfree=()
    while read -r fs total used av pct mnt; do
        [[ "$fs" == Filesystem ]] && continue
        use["$mnt"]="${pct%\%}"
        avail["$mnt"]="$av"
    done < <(df -P -m "${MOUNTS[@]}" | awk 'NF >= 6')
    while read -r vg lv sz; do
        [[ -n "$vg" && -n "$lv" ]] || continue
        lvsize["$vg/$lv"]="${sz%.*}"
    done < <(lvs --noheadings --units m --nosuffix -o vg_name,lv_name,lv_size)
    for vg in "${VGS[@]}"; do
        fr="$(vgs --noheadings --units m --nosuffix -o vg_free "$vg" | awk 'NF {print int($1); exit}')"
        vgfree["$vg"]="${fr:-0}"
    done
}

other_with_room() {
    local ignored="$1" m
    for m in "${MOUNTS[@]}"; do
        [[ "$m" == "$ignored" ]] && continue
        if (( ${avail[$m]:-0} >= ROOM )); then printf '%s' "$m"; return 0; fi
    done
    return 1
}

grow() {
    local vg="$1" lv="$2" mnt="$3" key="$1/$2" other free
    if other="$(other_with_room "$mnt")"; then
        log "[REPORT] $key à ${use[$mnt]}%, mais $other conserve ${avail[$other]} MiB libres : pas d'extension."
        return
    fi
    free="${vgfree[$vg]:-0}"
    if (( free >= STEP )); then
        if [[ "$ALLOW" == YES ]]; then
            log "[ACTION] $key atteint ${use[$mnt]}% : extension +$STEP MiB."
            if lvextend -r -L "+${STEP}M" "/dev/$vg/$lv"; then
                read_state
                log "[OK] Extension de $key terminée."
            else
                log "[ECHEC] lvextend a échoué pour $key ; surveillance poursuivie."
            fi
        else
            log "[SIMULATION] lvextend -r -L +${STEP}M /dev/$vg/$lv"
        fi
    elif (( free > 0 )); then
        if [[ "$ALLOW" == YES ]]; then
            log "[ACTION] $key : reliquat VG de $free MiB, allocation du disponible."
            if lvextend -r -l +100%FREE "/dev/$vg/$lv"; then
                read_state
                log "[OK] Allocation du reliquat terminée pour $key."
            else
                log "[ECHEC] Allocation du reliquat impossible pour $key ; surveillance poursuivie."
            fi
        else
            log "[SIMULATION] lvextend -r -l +100%FREE /dev/$vg/$lv ($free MiB)."
        fi
    else
        log "[ALERTE] $vg n'a plus d'espace libre : extension de $key impossible."
    fi
}

while true; do
    read_state
    line=""
    for item in "${TARGETS[@]}"; do
        IFS=: read -r vg lv mnt <<< "$item"
        line+=" | $vg/$lv ${use[$mnt]:-?}% libresFS=${avail[$mnt]:-?}MiB LV=${lvsize[$vg/$lv]:-?}MiB"
    done
    for vg in "${VGS[@]}"; do line+=" | libre $vg=${vgfree[$vg]:-?}MiB"; done
    log "[MESURE]$line"

    for item in "${TARGETS[@]}"; do
        IFS=: read -r vg lv mnt <<< "$item"
        if [[ "${use[$mnt]:-}" =~ ^[0-9]+$ ]] && (( use[$mnt] >= THRESHOLD )); then
            grow "$vg" "$lv" "$mnt"
        fi
    done
    sleep "$INTERVAL"
done
