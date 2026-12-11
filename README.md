# LVM Manager

Gestionnaire expérimental LVM en C/POSIX threads et Bash : génération concurrente de fichiers, suivi de l'occupation et démonstration du redimensionnement des volumes logiques.

## Architecture logicielle actuelle

- `src/main.c` : initialisation, synchronisation et arrêt des threads.
- `src/workers.c` : threads Creator et Deleter, génération des fichiers et journalisation.
- `src/core.c` : configuration, délais exponentiels (processus de Poisson) et historique CSV.
- `scripts/monitor.sh` : moniteur Bash de l'architecture historique à un seul LV.
- `scripts/run-demo.sh` : compilation et lancement de la démonstration historique.

Le générateur conserve deux threads POSIX, un maximum absolu de 100 fichiers simultanés, des fichiers de 10 à 100 Mio et un historique dans `logs/history.csv`.

## Architecture LVM cible du laboratoire

Deux disques virtuels dédiés sont initialisés chacun comme PV, puis réunis dans un VG commun :

```text
Disque virtuel 1                  Disque virtuel 2
      PV1                              PV2
        \                              /
         +------ VG vg_lvm_manager ----+
                        |
              +---------+---------+
              |         |         |
            LV1       LV2       LV3
           ext4      ext4      ext4
```

Les trois LV partagent la capacité du VG. L'espace libre du VG peut être attribué à n'importe quel LV. Si le VG n'a plus d'extents libres, une opération de réallocation depuis un LV donneur vers un LV bénéficiaire peut être envisagée.

**Important :** cette architecture à deux PV et trois LV est la cible du laboratoire. Le code actuellement présent dans cette branche n'implémente pas encore la gestion de trois points de montage ni le transfert automatique d'espace entre LV. `scripts/monitor.sh` et `scripts/run-demo.sh` ciblent encore le LV historique `lv_data`. Ne lancez pas ces scripts en pensant qu'ils pilotent déjà les trois LV.

## Règles de sécurité et de redimensionnement

- Ne jamais utiliser le disque système ni le VG système RHEL. Identifier les deux disques de laboratoire avec `lsblk -f` et vérifier leurs tailles et leurs points de montage avant toute opération.
- Ne jamais réduire la taille d'un disque virtuel dans l'hyperviseur alors qu'il est utilisé comme PV.
- Pour réduire un LV ext4, il faut arrêter les applications qui l'utilisent, démonter le système de fichiers, vérifier et réduire ext4, puis seulement réduire le LV. Une erreur d'ordre ou une taille cible trop petite peut détruire les données.
- Le démontage impose une interruption de service : une réduction de LV ext4 n'est pas une opération transparente en continu.
- Préférer d'abord l'allocation des extents libres du VG. Ne réduire un LV donneur que si sa capacité utilisée permet réellement cette réduction et si les données sont sauvegardées.

## Compilation

Depuis la racine du dépôt :

```bash
make clean
make
```

## Démonstration logicielle actuelle (un seul LV)

La démonstration existante utilise `/mnt/lvm-manager` et `vg_lvm_manager/lv_data`. Elle ne doit être utilisée que si ce LV historique est encore monté et validé :

```bash
findmnt /mnt/lvm-manager
sudo lvs -o vg_name,lv_name,lv_size
sudo vgs vg_lvm_manager
```

Le moniteur est en simulation par défaut. Le mode actif historique utilise `ALLOW_LV_EXTEND=YES`; ne l'activer que si la cible affichée est vérifiée. Cette démonstration réalise une extension du LV unique, pas une redistribution entre trois LV.

## Paramètres historiques du générateur

| Variable | Défaut | Rôle |
|---|---:|---|
| LM_CREATE_RATE | 120 | Taux moyen de création (fichiers/minute) |
| LM_DELETE_RATE | 1 | Taux moyen de suppression (fichiers/minute) |
| LM_MAX_FILES | 100 | Nombre maximal de fichiers simultanés |
| LM_FILE_MIN_MB | 99 | Taille minimale dans la démonstration (Mio) |
| LM_FILE_MAX_MB | 100 | Taille maximale dans la démonstration (Mio) |
| LM_DEMO_THRESHOLD | 90 | Seuil historique d'extension (%) |
| LM_EXTENSION_GB | 1 | Pas d'extension historique (Gio) |
| LM_MAX_LV_GB | 20 | Plafond historique du LV (Gio) |

Les taux suivent une loi de Poisson : ils représentent des moyennes, pas une cadence fixe. Le délai d'atteinte du seuil dépend de l'espace initial, des tirages aléatoires et des performances de la VM.

## Vérification de l'historique

```bash
ls -lh /mnt/lvm-manager
tail -n 10 logs/history.csv
df -hT /mnt/lvm-manager
sudo pvs
sudo vgs
sudo lvs
```

Le CSV contient `timestamp,operation,filename,size_mb`.
