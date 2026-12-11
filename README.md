# LVM-Manager — branche `final`

Gestion automatique d'un volume logique LVM sous RHEL 10.3.

## Architecture

- `lvm.c` : générateur de charge avec **deux threads POSIX**.
  - Thread CREATE : crée des fichiers de 10 à 100 Mio.
  - Thread DELETE : supprime des fichiers actifs.
  - Mutex + variable de condition pour protéger le registre partagé.
  - Maximum : 100 fichiers simultanés.
  - Historique : `logs/history.log`.
- `monitor.sh` : surveille un LV et déclenche son extension à partir de 90 %.
  - La loi de Poisson calcule la **quantité de stockage ajoutée**.
  - Historique : `logs/extension_history.log`.
  - `lvextend` agit uniquement sur le LV, sans option `-r`.

## Prérequis

Sur RHEL :

```bash
sudo dnf install -y gcc make lvm2 util-linux gawk
```

Le volume logique doit déjà exister et être monté. Les valeurs par défaut sont :

- VG : `vg_lvm_manager`
- LV : `lv_data`
- Montage : `/mnt/lvm-manager`

Elles peuvent être modifiées par variables d'environnement.

## Compilation

Depuis la racine du dépôt :

```bash
gcc -Wall -Wextra -O2 -pthread -o lvm lvm.c -lm
```

## Exécution — deux terminaux

Terminal 1 : moniteur (root).

```bash
sudo VG_NAME=vg_lvm_manager LV_NAME=lv_data MOUNT_POINT=/mnt/lvm-manager \
  THRESHOLD=90 TARGET_USAGE=80 POISSON_UNIT=16 INTERVAL=2 bash monitor.sh
```

Terminal 2 : générateur (utilisateur normal).

```bash
MIN_MB=10 MAX_MB=100 MAX_FILES=100 CREATE_RATE=0.15 DELETE_RATE=0.12 \
  ./lvm /mnt/lvm-manager
```

Les taux CREATE_RATE et DELETE_RATE sont des paramètres lambda (événements par seconde) des processus de Poisson qui déterminent les temps entre opérations. Ils sont indépendants du calcul de taille d'extension dans le moniteur.

Arrêt : `Ctrl+C` dans chaque terminal. Le générateur attend les signaux et arrête proprement ses deux threads.

## Calcul Poisson de l'extension

Au seuil de 90 %, le moniteur mesure l'espace utilisé `U` et la taille actuelle du LV `C`. Il estime l'extension nécessaire pour viser 80 % d'occupation :

```
besoin_Mio = ceil((U / 0.80 - C) / 1 Mio)
lambda = besoin_Mio / POISSON_UNIT
N ~ Poisson(lambda)
extension_proposee_Mio = N * POISSON_UNIT
```

Par défaut, `POISSON_UNIT=16` Mio. Le tirage est borné par l'espace libre du VG. Si le tirage donne zéro, le moniteur propose une unité minimale. Si l'extension tirée est insuffisante pour repasser sous 90 %, le cycle suivant recalcule le besoin et effectue un nouveau tirage.

Exemple : pour un besoin estimé de 64 Mio avec une unité de 16 Mio, lambda vaut 4. La quantité ajoutée est un multiple aléatoire de 16 Mio, dont l'espérance vaut 64 Mio avant plafonnement par l'espace libre.

## Paramètres

| Variable | Défaut | Rôle |
|---|---:|---|
| `THRESHOLD` | 90 | Seuil qui déclenche l'extension |
| `TARGET_USAGE` | 80 | Occupation visée pour calculer le besoin |
| `POISSON_UNIT` | 16 Mio | Unité de quantification de l'extension |
| `INTERVAL` | 2 s | Fréquence de mesure |
| `MIN_MB` | 10 | Taille minimale d'un fichier |
| `MAX_MB` | 100 | Taille maximale d'un fichier |
| `MAX_FILES` | 100 | Nombre maximal de fichiers simultanés |
| `CREATE_RATE` | 0.15/s | Taux du processus de création |
| `DELETE_RATE` | 0.12/s | Taux du processus de suppression |

## Vérifications

```bash
sudo lvs
sudo vgs
df -h /mnt/lvm-manager
tail -f logs/history.log
sudo tail -f logs/extension_history.log
```

## Attention — extension LV uniquement

Ce mode exécute `lvextend` **sans** `-r` et ne lance pas `xfs_growfs`. Le LV devient plus grand, mais le système de fichiers XFS conserve sa taille précédente. L'espace ajouté n'est donc pas encore disponible pour les fichiers tant que le système de fichiers n'est pas agrandi séparément. C'est le comportement LV-only retenu pour cette simulation.

## Script de préparation

`setup.sh` est encore l'ancien laboratoire multi-LV à base de deux disques loop et de volumes ext4. Il n'est pas aligné sur les valeurs par défaut mono-LV de cette branche. Ne lance pas `setup.sh create` sur le laboratoire existant : le VG/LV de test est déjà préparé séparément.
