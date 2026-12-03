#!/bin/bash
# monitor.sh - surveille un LV et l'agrandit quand le disque est plein a 90%.
# Usage (en root) :
#   sudo VG=myvgname LV=mylvname MOUNT=/mnt/lvtest ./monitor.sh

# Reglages (variables d'environnement, avec valeurs par defaut)
VG=${VG:-myvgname}
LV=${LV:-mylvname}
MOUNT=${MOUNT:-/mnt/lvtest}
PIDFILE=/tmp/lv_monitor.pid
LIMIT=90          # seuil d'usage en %
STEP=256          # taille d'agrandissement en Mo
INTERVAL=5        # secondes entre deux mesures

# Securites au demarrage
if [ "$EUID" -ne 0 ]; then
    echo "Lance ce script en root (sudo)."; exit 1
fi
if ! mountpoint -q "$MOUNT"; then
    echo "$MOUNT n'est pas un point de montage - arret."; exit 1
fi

# Ecrit notre PID (lu par le programme C) et le supprime a la sortie
echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT
trap 'exit 0' INT TERM

while true; do
    # Usage du systeme de fichiers en % (chiffres seulement)
    usage=$(df --output=pcent "$MOUNT" | tail -1 | tr -dc '0-9')

    # PV du groupe : nom, taille, libre (en Mo)
    pv=$(pvs --noheadings --units m --nosuffix -o pv_name,pv_size,pv_free \
            -S "vg_name=$VG" | awk '{printf "%s %sM/%sM free ", $1, $2, $3}')

    # VG : taille et espace libre (en Mo)
    read -r vg_size vg_free <<< "$(vgs --noheadings --units m --nosuffix \
            -o vg_size,vg_free "$VG")"

    # LV : taille (en Mo)
    lv_size=$(lvs --noheadings --units m --nosuffix -o lv_size "$VG/$LV" | tr -d ' ')

    # Une seule ligne compacte
    echo "$(date +%T) | use ${usage}% | PV $pv| VG ${vg_size}M free ${vg_free}M | LV ${lv_size}M"

    # Espace libre du VG en entier (on enleve les decimales)
    free=${vg_free%%[.,]*}

    if [ "$usage" -ge "$LIMIT" ]; then
        if [ "$free" -ge "$STEP" ]; then
            echo ">>> usage >= ${LIMIT}% : extension de +${STEP}M"
            lvextend -r -L +${STEP}M "/dev/$VG/$LV"
        elif [ "$free" -gt 0 ]; then
            echo ">>> usage >= ${LIMIT}% : extension avec tout l'espace libre"
            lvextend -r -l +100%FREE "/dev/$VG/$LV"
        else
            echo "!!! VG plein : ajoute un disque (pvcreate + vgextend)"
        fi
    fi

    sleep "$INTERVAL"
done
