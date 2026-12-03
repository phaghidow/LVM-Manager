#!/bin/bash
# monitor.sh - surveille plusieurs LV et les agrandit quand ils se remplissent.
# AVANT d'agrandir, regarde si un AUTRE volume a deja assez de place libre :
# dans ce cas on n'agrandit pas (sinon on gaspille du stockage).
#
# Usage (en root) :
#   sudo ./monitor.sh
#   sudo THRESHOLD=90 STEP=128 ROOM=100 INTERVAL=5 ./monitor.sh

export LC_ALL=C                  # force le point decimal (420.00) dans lvs/vgs

# Reglages (modifiables depuis l'exterieur)
THRESHOLD=${THRESHOLD:-90}       # % d'usage qui declenche l'action
STEP=${STEP:-256}                # Mo ajoutes a chaque extension
ROOM=${ROOM:-128}                # Mo libres qu'un autre volume doit avoir pour
                                 # "prendre la suite" sans qu'on agrandisse
INTERVAL=${INTERVAL:-5}          # secondes entre deux mesures
PIDFILE=/tmp/lv_monitor.pid      # lu par lvm pour savoir que le monitor tourne

# Volumes surveilles, format VG:LV:POINT_DE_MONTAGE
TARGETS=("vg1:lv1:/mnt/lv1" "vg1:lv2:/mnt/lv2" "vg2:lv3:/mnt/lv3")

# Tableaux associatifs (cle -> valeur), remplis a chaque cycle
declare -A use avail size vgfree said VGLIST
MOUNTS=()

# --- Securites au demarrage ---------------------------------------------
if [ "$EUID" -ne 0 ]; then
    echo "Lance ce script en root (sudo)."; exit 1
fi
for t in "${TARGETS[@]}"; do
    IFS=: read -r vg lv mnt <<< "$t"          # coupe "vg1:lv1:/mnt/lv1" sur ":"
    if ! mountpoint -q "$mnt"; then
        echo "$mnt n'est pas monte - arret."; exit 1
    fi
    MOUNTS+=("$mnt")
    VGLIST["$vg"]=1                            # liste des VG, sans doublon
done

# Ecrit notre PID (lu par lvm) et le supprime a la sortie
echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT
trap 'exit 0' INT TERM

# --- Fonctions -------------------------------------------------------------

# Lit l'etat de TOUS les volumes avec seulement 3 commandes (df, lvs, vgs),
# quel que soit le nombre de volumes : le cout par cycle reste O(N).
read_state() {
    local fs total used av pct mnt vg lv sz fr
    use=(); avail=(); size=(); vgfree=()
    while read -r fs total used av pct mnt; do
        [ "$fs" = "Filesystem" ] && continue   # ligne d'en-tete
        use["$mnt"]=${pct%\%}                  # "42%" -> "42"
        avail["$mnt"]=$av                      # Mo libres dans le systeme de fichiers
    done < <(df -P -m "${MOUNTS[@]}")
    while read -r vg lv sz; do
        size["$vg/$lv"]=${sz%.*}               # "300.00" -> "300"
    done < <(lvs --noheadings --units m --nosuffix -o vg_name,lv_name,lv_size)
    while read -r vg fr; do
        vgfree["$vg"]=${fr%.*}
    done < <(vgs --noheadings --units m --nosuffix -o vg_name,vg_free)
}

# Affiche un message seulement s'il est different du dernier pour cette cle
# (evite de repeter la meme alerte toutes les 5 secondes).
say_once() {   # $1 = cle (vg/lv), $2 = message
    if [ "${said[$1]}" != "$2" ]; then
        echo "$2"
        said["$1"]=$2
    fi
}

# Cherche un AUTRE volume avec au moins ROOM Mo libres ; affiche son montage.
other_with_room() {   # $1 = point de montage a ignorer
    local t o
    for t in "${TARGETS[@]}"; do
        IFS=: read -r _ _ o <<< "$t"
        if [ "$o" != "$1" ] && [ "${avail[$o]}" -ge "$ROOM" ]; then
            echo "$o"
            return 0
        fi
    done
    return 1
}

# Un volume a atteint le seuil : on decide quoi faire.
grow() {   # $1 = VG, $2 = LV, $3 = point de montage
    local vg=$1 lv=$2 mnt=$3 key=$1/$2 other free

    # 1. Un autre volume a-t-il deja la place ? Alors pas d'extension.
    if other=$(other_with_room "$mnt"); then
        say_once "$key" "--> $key a ${use[$mnt]}% mais $other a ${avail[$other]}M libres : pas d'extension"
        return
    fi

    # 2. Sinon on agrandit le LV (et son systeme de fichiers grace a -r).
    free=${vgfree[$vg]}
    if [ "$free" -ge "$STEP" ]; then
        echo "--> $key a ${use[$mnt]}% : extension de +${STEP}M"
        lvextend -L +"${STEP}"M -r "/dev/$vg/$lv" > /dev/null && vgfree["$vg"]=$((free - STEP))
    elif [ "$free" -gt 0 ]; then
        echo "--> $key a ${use[$mnt]}% : extension avec tout le reste (${free}M)"
        lvextend -l +100%FREE -r "/dev/$vg/$lv" > /dev/null && vgfree["$vg"]=0
    else
        say_once "$key" "!!! [ALERTE] $vg est plein : impossible d'etendre $lv. Ajoute un disque (pvcreate + vgextend)."
    fi
}

# --- Boucle principale ---------------------------------------------------
echo "=== Surveillance (seuil ${THRESHOLD}%, pas ${STEP}M, toutes les ${INTERVAL}s) ==="
while true; do
    read_state

    # Une seule ligne compacte par cycle
    printf -v line '%(%T)T' -1                 # heure, sans lancer de processus
    for t in "${TARGETS[@]}"; do
        IFS=: read -r vg lv mnt <<< "$t"
        line+=" | $vg/$lv ${use[$mnt]}% ${size[$vg/$lv]}M"
    done
    for vg in "${!VGLIST[@]}"; do
        line+=" | libre $vg=${vgfree[$vg]}M"
    done
    echo "$line"

    # Decision pour chaque volume
    for t in "${TARGETS[@]}"; do
        IFS=: read -r vg lv mnt <<< "$t"
        if [ "${use[$mnt]}" -ge "$THRESHOLD" ]; then
            grow "$vg" "$lv" "$mnt"
        else
            said["$vg/$lv"]=""                 # sous le seuil : on pourra re-alerter
        fi
    done

    sleep "$INTERVAL"
done
