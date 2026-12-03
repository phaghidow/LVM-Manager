#!/bin/bash
# setup.sh - construit (create) ou detruit (wipe) le labo LVM de test.
# Usage (en root) :
#   sudo ./setup.sh create
#   sudo ./setup.sh wipe
#
# SECURITE : le script n'utilise QUE des fichiers "disque" attaches en loop
# dans $LAB. Il ne touche jamais a un vrai disque (nvme0n1, sda...).
#
# Schema construit :
#   disk1.img -> loop -> PV -> vg1 -> lv1 (/mnt/lv1)  lv2 (/mnt/lv2)
#   disk2.img -> loop -> PV -> vg2 -> lv3 (/mnt/lv3)

set -e                       # on s'arrete a la premiere erreur (sauf wipe)

# Reglages modifiables
LAB=/var/lvmlab              # dossier des faux disques
DISK_SIZE=1G                 # taille de chaque faux disque
LV_SIZE=300M                 # taille initiale de chaque LV
VGS=("vg1:1" "vg2:2")        # nom du VG : numero du disque
LVS=("vg1:lv1" "vg1:lv2" "vg2:lv3")   # VG : nom du LV

# Doit etre lance en root
if [ "$EUID" -ne 0 ]; then
    echo "Lance ce script en root : sudo $0 create|wipe"; exit 1
fi

# ---------------------------------------------------------------- create
create() {
    # 1. Verifier qu'il n'existe rien deja (evite d'ecraser un labo)
    for entry in "${VGS[@]}"; do
        vg=${entry%%:*}; n=${entry##*:}
        if vgs "$vg" &>/dev/null || [ -e "$LAB/disk$n.img" ]; then
            echo "$vg ou disk$n.img existe deja - lance d'abord : $0 wipe"
            exit 1
        fi
    done

    # 2. Faux disques -> loop -> PV -> VG
    mkdir -p "$LAB"
    for entry in "${VGS[@]}"; do
        vg=${entry%%:*}; n=${entry##*:}
        img="$LAB/disk$n.img"
        truncate -s "$DISK_SIZE" "$img"            # fichier "creux"
        loop=$(losetup --find --show "$img")       # le presente comme un disque
        echo "[$vg] $img -> $loop"
        pvcreate -y "$loop" > /dev/null            # PV
        vgcreate "$vg" "$loop" > /dev/null         # VG
    done

    # 3. LV -> ext4 -> montage
    for entry in "${LVS[@]}"; do
        vg=${entry%%:*}; lv=${entry##*:}
        lvcreate -y -L "$LV_SIZE" -n "$lv" "$vg" > /dev/null
        mkfs.ext4 -q "/dev/$vg/$lv"
        mkdir -p "/mnt/$lv"
        mount "/dev/$vg/$lv" "/mnt/$lv"
        chown "${SUDO_USER:-root}" "/mnt/$lv"      # ecriture sans root
        echo "[$lv] monte sur /mnt/$lv"
    done

    echo
    vgs
    lvs
}

# ------------------------------------------------------------------ wipe
wipe() {
    set +e                   # en nettoyage, on continue meme si une etape echoue
    echo "ATTENTION : supprime les LV, VG, PV et les fichiers de $LAB."
    echo "Toutes les donnees du labo seront perdues."
    read -r -p "Tape 'oui' pour continuer : " rep
    [ "$rep" = "oui" ] || { echo "Annule."; exit 0; }

    # 1. Demonter et supprimer les LV
    for entry in "${LVS[@]}"; do
        vg=${entry%%:*}; lv=${entry##*:}
        if mountpoint -q "/mnt/$lv"; then
            umount "/mnt/$lv" || echo "Impossible de demonter /mnt/$lv (arrete lvm et monitor)"
        fi
        lvremove -y "$vg/$lv" 2> /dev/null
        rmdir "/mnt/$lv" 2> /dev/null
    done

    # 2. Supprimer les VG, puis les PV, puis detacher les loops
    for entry in "${VGS[@]}"; do
        vg=${entry%%:*}; n=${entry##*:}
        img="$LAB/disk$n.img"
        vgremove -y "$vg" 2> /dev/null
        for loop in $(losetup -j "$img" -O NAME --noheadings 2> /dev/null); do
            pvremove -y "$loop" 2> /dev/null
            losetup -d "$loop"
        done
        rm -f "$img"
    done
    rmdir "$LAB" 2> /dev/null

    echo "Labo supprime."
}

# ------------------------------------------------------------------ main
case "$1" in
    create) create ;;
    wipe)   wipe ;;
    *)      echo "Usage : sudo $0 create | wipe"; exit 1 ;;
esac
