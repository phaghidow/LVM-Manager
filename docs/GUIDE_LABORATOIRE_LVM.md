# Guide pratique — Laboratoire LVM Manager

## 1. Architecture du laboratoire

Le disque dédié /dev/nvme0n2 (20 Gio) est initialisé comme PV. Il alimente le VG vg_lvm_manager, qui contient le LV lv_data (10 Gio à la création, étendu à 11 Gio lors du premier test). Le LV est formaté en XFS et monté sur /mnt/lvm-manager.

**Sécurité :** ne jamais utiliser le disque système /dev/nvme0n1 ni modifier le VG système rhel. Toutes les commandes d'extension doivent viser exclusivement vg_lvm_manager/lv_data.

## 2. Vérifications préalables

Depuis le dépôt :

    cd ~/LVM-Manager
    git branch --show-current
    findmnt /mnt/lvm-manager
    df -hT /mnt/lvm-manager
    sudo pvs
    sudo vgs
    sudo lvs

La branche attendue est feature/lvm-manager-v1. Le montage attendu est le LV vg_lvm_manager/lv_data sur /mnt/lvm-manager.

Si le dépôt n'est pas à jour :

    git pull origin feature/lvm-manager-v1
    make clean
    make

Ne poursuivre que si findmnt et lvs confirment le bon volume de laboratoire.

## 3. Préparation LVM (uniquement si le laboratoire n'existe pas)

Ces commandes sont destructives si elles sont répétées sur un volume déjà utilisé. Ne pas les relancer pour une démonstration ordinaire.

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

## 5. Démonstration RHEL en deux terminaux (procédure recommandée)

Sur une installation RHEL sans terminal graphique, lancer manuellement les deux programmes dans deux fenêtres/onglets de terminal. Ne pas utiliser scripts/run-demo.sh dans cet environnement : ce lanceur tente d'ouvrir un émulateur graphique (GNOME Terminal, Konsole ou xterm).

### 5.1 Préparer le laboratoire — une seule fois par session

Dans un terminal :

    cd ~/LVM-Manager
    git branch --show-current
    findmnt /mnt/lvm-manager
    df -hT /mnt/lvm-manager
    sudo lvs -o vg_name,lv_name,lv_size
    sudo vgs vg_lvm_manager
    make

Vérifier impérativement que le LV affiché est vg_lvm_manager/lv_data et qu'il est monté sur /mnt/lvm-manager. La branche doit être feature/lvm-manager-v1.

### 5.2 Terminal 1 — démarrer le moniteur Bash

Ouvrir le premier terminal et exécuter :

    cd ~/LVM-Manager
    mkdir -p logs
    sudo -v
    sudo env \
    LM_MOUNT_POINT=/mnt/lvm-manager \
    LM_VG_NAME=vg_lvm_manager \
    LM_LV_NAME=lv_data \
    LM_THRESHOLD_PERCENT=90 \
    LM_EXTENSION_GB=1 \
    LM_MAX_LV_GB=20 \
    LM_MONITOR_INTERVAL=2 \
    LM_MONITOR_PID_FILE=/tmp/lvm-manager-monitor.pid \
    ALLOW_LV_EXTEND=YES \
    bash scripts/monitor.sh 2>&1 | tee -a logs/monitor.log

Laisser ce terminal ouvert. Le moniteur affiche périodiquement l'occupation, la taille du LV et l'espace libre du VG. Lorsque l'occupation atteint 90 %, il demande une extension de 1 Gio, puis agrandit le système de fichiers XFS en ligne avec lvextend -r. Le plafond configuré est de 20 Gio.

### 5.3 Terminal 2 — démarrer le générateur C

Ouvrir un deuxième terminal et exécuter :

    cd ~/LVM-Manager
    LM_MOUNT_POINT=/mnt/lvm-manager \
    LM_MAX_FILES=100 \
    LM_CREATE_RATE=120 \
    LM_DELETE_RATE=1 \
    LM_FILE_MIN_MB=99 \
    LM_FILE_MAX_MB=100 \
    ./build/lvm-manager

Le terminal C affiche les créations [CREATE], les suppressions [DELETE], la taille des fichiers et le nombre de fichiers actifs. Le taux de suppression de 1 fichier/minute permet d'observer occasionnellement une suppression sans freiner fortement le remplissage. Les événements suivent un processus de Poisson : leur fréquence est aléatoire, donc le nombre exact et le moment des suppressions ne sont pas garantis.

Le générateur est limité à 100 fichiers simultanés. Les fichiers sont créés sur /mnt/lvm-manager et consomment réellement l'espace du LV.

### 5.4 Arrêter proprement la démonstration

1. Dans le terminal 2 (C), appuyer sur Ctrl+C. Le générateur s'arrête et conserve les fichiers restants.
2. Dans le terminal 1 (moniteur), appuyer sur Ctrl+C.
3. Vérifier l'état final avec les commandes ci-dessous.

    cd ~/LVM-Manager
    sudo lvs -o vg_name,lv_name,lv_size
    sudo vgs vg_lvm_manager
    df -hT /mnt/lvm-manager
    ls -lh /mnt/lvm-manager | head
    tail -n 20 logs/monitor.log
    tail -n 15 logs/history.csv

Résultat attendu après la prochaine extension : LV augmenté d'un Gio (dans l'état actuel, de 11 à 12 Gio), XFS agrandi, et espace libre du VG diminué d'environ un Gio. L'occupation en pourcentage baisse juste après l'extension, puis peut remonter si le générateur continue à créer des fichiers.

### 5.5 Refaire la démonstration

Chaque nouvelle exécution reprend la taille actuelle du LV. Dans l'état actuel, le LV fait 11 Gio : la prochaine extension le fera passer à 12 Gio si le seuil de 90 % est atteint et si le VG dispose d'espace libre.

Pour repartir avec un espace de données peu utilisé, arrêter d'abord les deux programmes, puis supprimer **uniquement les fichiers générés par le projet** :

    find /mnt/lvm-manager -maxdepth 1 -type f -name 'lvm_file_*.dat' -print
    find /mnt/lvm-manager -maxdepth 1 -type f -name 'lvm_file_*.dat' -delete
    df -hT /mnt/lvm-manager

La première commande affiche les fichiers ciblés ; vérifier la liste avant d'exécuter la seconde. Ne pas supprimer les autres fichiers. Relancer ensuite les étapes 5.2 et 5.3 dans les deux terminaux.

**Important :** XFS ne peut pas être réduit. Ne pas essayer de ramener le LV à 10 Gio après une extension. Chaque démonstration peut donc consommer un Gio supplémentaire, jusqu'au plafond de 20 Gio. Vérifier l'espace disponible avec sudo vgs vg_lvm_manager avant chaque essai.

### Paramètres réglables

| Variable | Valeur utilisée dans la démo | Description |
|---|---:|---|
| LM_THRESHOLD_PERCENT | 90 | Seuil d'extension (%) |
| LM_EXTENSION_GB | 1 | Pas d'extension (Gio) |
| LM_MAX_LV_GB | 20 | Plafond du LV (Gio) |
| LM_MONITOR_INTERVAL | 2 | Intervalle de surveillance (secondes) |
| LM_CREATE_RATE | 120 | Taux moyen de création par minute |
| LM_DELETE_RATE | 1 | Taux moyen de suppression par minute |
| LM_MAX_FILES | 100 | Nombre maximal de fichiers simultanés |
| LM_FILE_MIN_MB | 99 | Taille minimale des fichiers (Mio) |
| LM_FILE_MAX_MB | 100 | Taille maximale des fichiers (Mio) |

Les taux sont des moyennes, pas des délais fixes. La durée avant d'atteindre 90 % dépend de l'espace déjà utilisé, des tirages aléatoires et des performances de la machine.

## 6. Historique et contrôle après démonstration

    ls -lh /mnt/lvm-manager
    tail -n 15 logs/history.csv
    tail -n 20 logs/monitor.log
    df -hT /mnt/lvm-manager
    sudo lvs -o vg_name,lv_name,lv_size
    sudo vgs -o vg_name,vg_size,vg_free

## 7. Notions à expliquer

- PV (Physical Volume) : support physique initialisé pour LVM.
- VG (Volume Group) : réserve d'espace issue d'un ou plusieurs PV.
- LV (Logical Volume) : volume logique créé dans le VG.
- XFS : système de fichiers créé sur le LV.
- Threads POSIX : Creator et Deleter fonctionnent indépendamment.
- Mutex : protège les données partagées et le compteur de fichiers.
- Processus de Poisson : les délais entre événements suivent une loi exponentielle.
- Moniteur Bash : mesure l'occupation et déclenche lvextend -r après contrôle du montage.
- Extension en ligne : LVM agrandit le LV et XFS s'étend sans démonter le système de fichiers.

## 8. Nettoyage complet du laboratoire (destructif — ne pas faire pour une simple répétition)

Arrêter d'abord les deux processus. Vérifier une dernière fois le montage et les noms du VG/LV.

    findmnt /mnt/lvm-manager
    sudo lvs
    sudo vgs
    sudo umount /mnt/lvm-manager
    sudo lvremove /dev/vg_lvm_manager/lv_data
    sudo vgremove vg_lvm_manager
    sudo pvremove /dev/nvme0n2

Ces commandes suppriment les données du laboratoire. Ne jamais viser le VG rhel ni /dev/nvme0n1.
