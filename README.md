# LVM Manager

Gestionnaire LVM en C et Bash : génération de fichiers dans plusieurs systèmes de fichiers, surveillance de leur occupation et extension contrôlée des volumes logiques.

## Architecture LVM cible

Le laboratoire utilise **deux disques virtuels physiques distincts**, chacun dans son propre VG. Le premier VG héberge deux LV ; le second en héberge un :

```text
Disque virtuel 1                         Disque virtuel 2
      │                                       │
     PV1                                     PV2
      │                                       │
     vg1                                     vg2
   ┌──┴──┐                                    │
  lv1   lv2                                  lv3
   │     │                                    │
/mnt/lv1 /mnt/lv2                           /mnt/lv3

       lvm (C)                                  monitor.sh (Bash)
 crée / modifie / supprime              mesure l'usage des 3 volumes
 des fichiers dans les 3 volumes   ──►  et examine chaque LV à 90 %
                                        lvextend -r si les conditions
                                        le permettent
```

Dans la branche `main`, les supports étaient des fichiers `disk1.img` et `disk2.img` attachés avec `losetup`. Dans la VM, ces images doivent être remplacées par **les deux disques virtuels dédiés** ajoutés à la machine. Le principe LVM reste identique : un PV et un VG par disque, puis les LV indiqués ci-dessus.

## Logique du moniteur

À chaque cycle, le moniteur relève l'utilisation et l'espace disponible de chacun des trois systèmes de fichiers, ainsi que l'espace libre de `vg1` et `vg2`.

Lorsqu'un volume atteint le seuil (90 % par défaut) :

1. Il vérifie si **un autre système de fichiers surveillé** dispose déjà d'au moins `ROOM` Mio disponibles. Si oui, il reporte l'extension : le générateur peut continuer à créer de nouveaux fichiers dans le volume le plus libre.
2. Sinon, il utilise l'espace libre du **VG auquel appartient le LV concerné** pour l'agrandir avec `lvextend -r`.
3. Si ce VG ne dispose pas d'assez d'espace pour le pas demandé, il peut utiliser le reste disponible.
4. Si le VG est vide d'extents libres, il signale qu'il faut ajouter de la capacité à ce VG.

**Important :** `vg1` et `vg2` sont indépendants. L'espace libre de `vg2` ne peut pas être directement attribué à `lv1` ou `lv2`, et l'espace libre de `vg1` ne peut pas être directement attribué à `lv3`. Le test `ROOM` sert à éviter une extension prématurée lorsqu'un autre point de montage a de la place ; il ne transfère pas physiquement de l'espace entre les VG. Les LV ne sont jamais réduits automatiquement.

## État de la branche feature/lvm-manager-v1

Cette branche contient actuellement une version réorganisée du générateur C (deux threads POSIX Creator/Deleter, délais de Poisson, maximum de 100 fichiers, tailles configurables de 10 à 100 Mio et historique CSV), mais le générateur et le moniteur présents ciblent encore l'ancien montage unique `/mnt/lvm-manager` et le LV `vg_lvm_manager/lv_data`.

L'architecture multi-disque décrite ci-dessus est la cible à porter depuis `main`. **Les scripts de cette branche ne sont pas encore prêts à gérer `vg1/lv1`, `vg1/lv2` et `vg2/lv3` sur les vrais disques de la VM.** Ne lancez pas l'ancien moniteur en mode actif pour tester cette architecture.

## Identification des disques de la VM

Avant toute initialisation, repérer les disques avec :

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL
sudo pvs
sudo vgs
sudo lvs -a -o +devices
```

Les noms des périphériques dépendent de la configuration de la VM. Ne pas supposer que le second disque porte un nom précis. Ne jamais initialiser, formater ou nettoyer le disque système (dans l'environnement actuel, `/dev/nvme0n1`) ni le VG système `rhel`.

## Références de la branche main

Dans `main`, les rôles sont :
- `setup.sh` : crée/détruit l'ancien laboratoire basé sur des fichiers image loop ;
- `lvm.c` : générateur de charge multi-montage ;
- `monitor.sh` : surveille `vg1/lv1`, `vg1/lv2`, `vg2/lv3`.

Le `setup.sh` de `main` utilise des fichiers image et ne doit **pas** être lancé pour préparer les vrais disques de la VM.

## Compilation du code actuel de feature

```bash
cd ~/LVM-Manager
make clean
make
```

La compilation ne modifie pas le stockage.

## Paramètres du générateur actuel

| Variable | Défaut | Rôle |
|---|---:|---|
| LM_CREATE_RATE | 120 | Taux moyen de création (fichiers/minute) |
| LM_DELETE_RATE | 1 | Taux moyen de suppression (fichiers/minute) |
| LM_MAX_FILES | 100 | Nombre maximal de fichiers simultanés |
| LM_FILE_MIN_MB | 10 | Taille minimale (Mio) |
| LM_FILE_MAX_MB | 100 | Taille maximale (Mio) |

Les taux suivent une loi de Poisson : ils représentent des moyennes, pas une cadence fixe.

## Vérifications

```bash
df -hT /mnt/lv1 /mnt/lv2 /mnt/lv3
sudo pvs
sudo vgs
sudo lvs -a -o +devices
```

L'historique du générateur actuel est stocké dans `logs/history.csv` (timestamp, opération, nom du fichier et taille).
