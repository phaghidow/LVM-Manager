#!/usr/bin/env bash
# Provisionne le labo sur deux disques virtuels dédiés (aucune image loop).
# Usage : sudo DISK1=/dev/xxx DISK2=/dev/yyy bash scripts/setup-vm-lvm.sh
set -Eeuo pipefail

DISK1="${DISK1:-}"
DISK2="${DISK2:-}"
LV1_SIZE="${LV1_SIZE:-300M}"
LV2_SIZE="${LV2_SIZE:-300M}"
LV3_SIZE="${LV3_SIZE:-300M}"
OWNER="${SUDO_USER:-root}"

die() { echo "[FATAL] $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "Lancer avec sudo."
[[ -n "$DISK1" && -n "$DISK2" ]] || die "Définir DISK1 et DISK2 avec les chemins confirmés par lsblk."
[[ "$DISK1" != "$DISK2" ]] || die "DISK1 et DISK2 doivent être différents."

for cmd in lsblk findmnt wipefs pvs vgs lvs pvcreate vgcreate lvcreate mkfs.ext4 mount mountpoint blockdev readlink; do
    command -v "$cmd" >/dev/null 2>&1 || die "Commande absente : $cmd"
done

DISK1="$(readlink -f "$DISK1")"
DISK2="$(readlink -f "$DISK2")"
root_source="$(readlink -f "$(findmnt -n -o SOURCE /)")"
root_chain="$(lsblk -s -nrpo NAME "$root_source" 2>/dev/null || true)"
check_disk() {
    local disk="$1" kind size mounts
    [[ -b "$disk" ]] || die "$disk n'est pas un périphérique bloc."
    kind="$(lsblk -dn -o TYPE "$disk" | xargs)"
    [[ "$kind" == disk ]] || die "$disk n'est pas un disque entier (type=$kind)."
    grep -Fxq "$disk" <<< "$root_chain" && die "$disk participe au système de fichiers racine."
    mounts="$(lsblk -nrpo MOUNTPOINT "$disk" | sed '/^[[:space:]]*$/d')"
    [[ -z "$mounts" ]] || die "$disk possède déjà des points de montage : $mounts"
    pvs --noheadings -o pv_name 2>/dev/null | awk '{$1=$1;print}' | grep -Fxq "$disk" &&
        die "$disk est déjà un Physical Volume."
    if [[ -n "$(wipefs -n "$disk" 2>/dev/null)" ]]; then
        die "$disk contient déjà une signature. Arrêt sans modification ; inspecter le disque manuellement."
    fi
    size="$(blockdev --getsize64 "$disk")"
    (( size >= 700 * 1024 * 1024 )) || die "$disk est trop petit pour la configuration initiale de 300M par LV."
}
check_disk "$DISK1"
check_disk "$DISK2"

vgs vg1 >/dev/null 2>&1 && die "vg1 existe déjà."
vgs vg2 >/dev/null 2>&1 && die "vg2 existe déjà."
for m in /mnt/lv1 /mnt/lv2 /mnt/lv3; do
    mountpoint -q "$m" && die "$m est déjà monté."
done

echo "Les deux disques suivants vont être initialisés et leurs données existantes seront perdues :"
echo "  DISK1=$DISK1 -> vg1 -> lv1, lv2"
echo "  DISK2=$DISK2 -> vg2 -> lv3"
echo "Les LV initiaux : lv1=$LV1_SIZE, lv2=$LV2_SIZE, lv3=$LV3_SIZE"
read -r -p "Pour confirmer, saisir exactement CREATE-LVM-LAB : " answer
[[ "$answer" == "CREATE-LVM-LAB" ]] || die "Confirmation incorrecte ; aucune modification effectuée."

pvcreate "$DISK1"
vgcreate vg1 "$DISK1"
pvcreate "$DISK2"
vgcreate vg2 "$DISK2"

lvcreate -L "$LV1_SIZE" -n lv1 vg1
lvcreate -L "$LV2_SIZE" -n lv2 vg1
lvcreate -L "$LV3_SIZE" -n lv3 vg2

mkfs.ext4 -F /dev/vg1/lv1
mkfs.ext4 -F /dev/vg1/lv2
mkfs.ext4 -F /dev/vg2/lv3

mkdir -p /mnt/lv1 /mnt/lv2 /mnt/lv3
mount /dev/vg1/lv1 /mnt/lv1
mount /dev/vg1/lv2 /mnt/lv2
mount /dev/vg2/lv3 /mnt/lv3
chown "$OWNER" /mnt/lv1 /mnt/lv2 /mnt/lv3

echo "[OK] Laboratoire créé."
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$DISK1" "$DISK2"
pvs
vgs
lvs -a -o +devices
df -hT /mnt/lv1 /mnt/lv2 /mnt/lv3
