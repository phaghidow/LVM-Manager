# LVM Manager

Gestionnaire LVM automatique en C/POSIX threads et Bash : génération concurrente de fichiers, surveillance de l'occupation et extension du volume logique lorsque le seuil est atteint.

## Architecture

- `src/main.c` : initialisation, synchronisation et arrêt propre.
- `src/workers.c` : threads Creator et Deleter.
- `src/core.c` : configuration, délais de Poisson et historique CSV.
- `include/lvm_manager.h` : interface commune.
- `scripts/monitor.sh` : surveillance et décision d'extension LVM.
- `scripts/run-demo.sh` : lanceur global (compilation, moniteur et programme C).

Le projet conserve deux threads POSIX, des fichiers de 10 à 100 Mio, un maximum absolu de 100 fichiers et un historique des opérations dans `logs/history.csv`.

## Laboratoire utilisé

Le laboratoire de TP est configuré sur un disque virtuel dédié de 20 Gio :

```text
/dev/nvme0n2
    └── PV
        └── VG : vg_lvm_manager
            └── LV : lv_data (10 Gio au départ)
                └── XFS : /mnt/lvm-manager
```

Le script vérifie que `/mnt/lvm-manager` est réellement monté depuis `/dev/vg_lvm_manager/lv_data` avant d'autoriser l'extension. Il ne cible jamais le VG système `rhel` ni le disque système `/dev/nvme0n1`.

## Prérequis

Sur RHEL :

```bash
sudo dnf install -y gcc make lvm2 util-linux
```

Le laboratoire LVM doit déjà être préparé et monté. Le détail de préparation figure dans [le guide du laboratoire](docs/GUIDE_LABORATOIRE_LVM.md).

## Démonstration automatique — un seul lancement

Depuis la racine du dépôt :

```bash
chmod +x scripts/run-demo.sh
./scripts/run-demo.sh
```

Le lanceur :
1. vérifie le point de montage, le VG et le LV attendus ;
2. compile automatiquement le programme avec `make` ;
3. demande l'autorisation administrateur une seule fois ;
4. démarre le moniteur Bash en mode actif ;
5. ouvre un deuxième terminal qui affiche les mesures et les décisions du moniteur ;
6. lance le programme C dans le terminal initial.

Le programme C affiche les créations et suppressions. Le deuxième terminal affiche le pourcentage d'occupation et déclenche `lvextend -r` lorsque le seuil est atteint et que l'espace disponible le permet. À l'arrêt du programme avec Ctrl+C, le lanceur arrête aussi le moniteur.

### Paramètres de démonstration

Le lanceur utilise par défaut un seuil de démonstration de 40 % afin de rendre l'extension observable sur le LV initial de 10 Gio. Le seuil normal de `monitor.sh` reste 90 %.

| Variable | Défaut | Rôle |
|---|---:|---|
| `LM_DEMO_THRESHOLD` | 40 | Seuil de la démonstration |
| `LM_EXTENSION_GB` | 1 | Pas d'extension |
| `LM_MAX_LV_GB` | 20 | Plafond du LV |
| `LM_MONITOR_INTERVAL` | 3 | Intervalle de surveillance en secondes |
| `LM_CREATE_RATE` | 12 | Taux initial de création par minute |
| `LM_DELETE_RATE` | 0.5 | Taux initial de suppression par minute |
| `LM_MAX_FILES` | 100 | Maximum de fichiers (plafond absolu) |

Exemple pour revenir au seuil normal :

```bash
LM_DEMO_THRESHOLD=90 ./scripts/run-demo.sh
```

Le mode actif est réservé au laboratoire dédié décrit ci-dessus. Ne lance pas ce script sur un autre montage ou un autre VG/LV.

## Mode simulation manuel

Pour observer les décisions sans modifier le stockage, le moniteur peut toujours être lancé séparément en mode simulation (valeur par défaut) :

```bash
sudo env LM_MOUNT_POINT=/mnt/lvm-manager \
  LM_VG_NAME=vg_lvm_manager \
  LM_LV_NAME=lv_data \
  LM_THRESHOLD_PERCENT=1 \
  LM_MONITOR_INTERVAL=3 \
  ./scripts/monitor.sh
```

Sans `ALLOW_LV_EXTEND=YES`, aucune extension réelle n'est effectuée.

## Historique et vérification

```bash
ls -lh /mnt/lvm-manager
tail -n 10 logs/history.csv
df -hT /mnt/lvm-manager
sudo lvs
sudo vgs
```

Le CSV contient : `timestamp,operation,filename,size_mb`.

## Arrêt et nettoyage

Arrêter la démonstration avec Ctrl+C dans le terminal du programme C. Le lanceur arrête le moniteur automatiquement. Les fichiers de test restants sont conservés sur le volume.

Le nettoyage LVM est décrit dans le guide. Il supprime les données du laboratoire : vérifier impérativement les noms du VG, du LV et du disque avant toute opération de suppression.
