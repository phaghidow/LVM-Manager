# Guide pratique — Laboratoire LVM Manager

## 1. Architecture du laboratoire

Le disque dédié /dev/nvme0n2 (20 Gio) est initialisé comme PV. Il alimente le VG vg_lvm_manager, qui contient le LV lv_data (10 Gio initialement). Le LV est formaté en XFS et monté sur /mnt/lvm-manager.

Ne jamais utiliser le disque système /dev/nvme0n1 ni modifier le VG système rhel.

## 2. Vérifications préalables

    lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL
    findmnt /mnt/lvm-manager
    df -hT /mnt/lvm-manager
    sudo pvs
    sudo vgs
    sudo lvs

Le montage attendu est le LV vg_lvm_manager/lv_data sur /mnt/lvm-manager.

## 3. Préparation LVM (uniquement si le laboratoire n'existe pas)

Ces commandes sont destructives si elles sont répétées sur un volume déjà utilisé. Vérifier le disque dédié avant toute exécution.

    sudo pvcreate /dev/nvme0n2
    sudo vgcreate vg_lvm_manager /dev/nvme0n2
    sudo lvcreate -L 10G -n lv_data vg_lvm_manager
    sudo mkfs.xfs /dev/vg_lvm_manager/lv_data
    sudo mkdir -p /mnt/lvm-manager
    sudo mount /dev/vg_lvm_manager/lv_data /mnt/lvm-manager
    sudo chown rheluser:rheluser /mnt/lvm-manager

## 4. Test C limité

Depuis ~/LVM-Manager :

    make clean
    make
    LM_MOUNT_POINT=/mnt/lvm-manager LM_MAX_FILES=3 LM_CREATE_RATE=10 LM_DELETE_RATE=2 ./build/lvm-manager

Le test crée des fichiers de 10 à 100 Mio. Arrêter avec Ctrl+C. Les fichiers restants sont conservés.

## 5. Démonstration automatique dans deux terminaux

Lancer une seule commande depuis la racine du dépôt :

    bash scripts/run-demo.sh

Le lanceur contrôle le montage, puis vérifie le VG et le LV avec sudo lvs et sudo vgs. Il compile, démarre le moniteur Bash en mode actif et ouvre un deuxième terminal.

Terminal 1 (C) : affiche la configuration et chaque création/suppression, la taille du fichier et le nombre de fichiers actifs.

Terminal 2 (Bash) : affiche l'occupation XFS, la taille du LV, l'espace libre du VG, le seuil, la demande d'extension et le résultat de lvextend -r.

Le seuil par défaut est 90 %. Le LV est agrandi par pas de 1 Gio, jusqu'au plafond de 20 Gio. Le contrôle du périphérique monté empêche le moniteur de viser un autre volume. Ctrl+C dans le terminal C arrête le moniteur ; les fichiers restants sont conservés.

### Paramètres réglables

| Variable | Défaut | Description |
|---|---:|---|
| LM_DEMO_THRESHOLD | 90 | Seuil d'extension (%) |
| LM_EXTENSION_GB | 1 | Pas d'extension (Gio) |
| LM_MAX_LV_GB | 20 | Plafond LV (Gio) |
| LM_MONITOR_INTERVAL | 2 | Intervalle de surveillance (secondes) |
| LM_CREATE_RATE | 110 | Taux moyen de création par minute |
| LM_DELETE_RATE | 0.1 | Taux moyen de suppression par minute |
| LM_MAX_FILES | 100 | Nombre maximal de fichiers |
| LM_FILE_MIN_MB | 90 | Taille minimale (Mio) |
| LM_FILE_MAX_MB | 100 | Taille maximale (Mio) |

Les délais sont aléatoires selon une loi exponentielle (processus de Poisson). Le taux est une moyenne, pas un délai fixe. Les valeurs par défaut visent environ une minute pour atteindre le seuil sur le LV initial, sans garantir une durée exacte : les performances du disque et les tirages aléatoires influencent le résultat.

Pour ralentir la génération et augmenter les suppressions :

    LM_CREATE_RATE=60 LM_DELETE_RATE=2 LM_FILE_MIN_MB=50 LM_FILE_MAX_MB=80 bash scripts/run-demo.sh

## 6. Historique et contrôle après démonstration

    ls -lh /mnt/lvm-manager
    tail -n 15 logs/history.csv
    df -hT /mnt/lvm-manager
    sudo lvs -o vg_name,lv_name,lv_size
    sudo vgs -o vg_name,vg_size,vg_free

## 7. Notions à expliquer

- PV : support physique initialisé pour LVM.
- VG : réserve d'espace issue d'un ou plusieurs PV.
- LV : volume logique créé dans le VG.
- XFS : système de fichiers créé sur le LV.
- Threads POSIX : Creator et Deleter fonctionnent indépendamment.
- Mutex : protège les données partagées et le compteur de fichiers.
- Processus de Poisson : les délais entre événements suivent une loi exponentielle.
- Moniteur Bash : mesure l'occupation et déclenche lvextend -r après contrôle du montage.

## 8. Nettoyage (destructif)

Arrêter d'abord les deux processus. Vérifier une dernière fois le montage et les noms du VG/LV.

    findmnt /mnt/lvm-manager
    sudo lvs
    sudo vgs
    sudo umount /mnt/lvm-manager
    sudo lvremove /dev/vg_lvm_manager/lv_data
    sudo vgremove vg_lvm_manager
    sudo pvremove /dev/nvme0n2

Ces commandes suppriment les données du laboratoire. Ne jamais viser le VG rhel ni /dev/nvme0n1.
