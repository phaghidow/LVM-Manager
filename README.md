# LVM-Manager — branche `final`

Gestion automatique d'un volume logique LVM sous RHEL 10.3.

## Architecture

- `lvm.c` : générateur de charge à deux threads POSIX.
  - CREATE crée des fichiers; DELETE supprime des fichiers actifs.
  - Mutex + variable de condition pour protéger le registre partagé.
  - Maximum : 100 fichiers simultanés.
  - Les tailles sont configurables par `MIN_MB` et `MAX_MB` (10–100 Mio par défaut, sans limite codée à ces valeurs).
  - Les intervalles CREATE/DELETE sont configurables.
  - Aucun calcul de Poisson dans le générateur.
- `monitor.sh` : surveille le pourcentage réel du système de fichiers.
  - Déclenchement à 90 %.
  - Poisson sert uniquement à calculer la quantité à ajouter.
  - `lvextend -r` agrandit le LV et le système de fichiers en une opération.
  - Historique : `logs/extension_history.log`.

## Compilation

```bash
gcc -Wall -Wextra -O2 -pthread -o lvm lvm.c -lm
```

## Exécution — deux terminaux

Terminal 1 : moniteur (root).

```bash
sudo VG_NAME=vg_lvm_manager LV_NAME=lv_data MOUNT_POINT=/mnt/lvm-manager \
  THRESHOLD=90 TARGET_USAGE=80 POISSON_UNIT=16 INTERVAL=2 bash monitor.sh
```

Terminal 2 : générateur.

```bash
MIN_MB=10 MAX_MB=100 MAX_FILES=100 \
CREATE_INTERVAL=0.5 DELETE_INTERVAL=4 \
./lvm /mnt/lvm-manager
```

Le générateur tente une création toutes les 0,5 s et une suppression toutes les 4 s. Ce déséquilibre favorise une augmentation nette de l'occupation jusqu'au seuil. Si tu veux des fichiers plus grands, change les bornes, par exemple `MIN_MB=80 MAX_MB=250`. Les valeurs doivent rester adaptées à l'espace disponible sur le disque de test.

Le générateur continue pendant que le moniteur exécute `lvextend -r`. Arrêt : `Ctrl+C` dans chaque terminal.

## Calcul Poisson de l'extension

Au seuil de 90 %, le moniteur mesure l'espace utilisé `U` et la capacité actuelle du système de fichiers `C`. Il estime la taille à ajouter pour viser 80 % :

```
besoin_Mio = ceil((U / 0.80 - C) / 1 Mio)
lambda = besoin_Mio / POISSON_UNIT
N ~ Poisson(lambda)
ajout_Mio = max(1, N) * POISSON_UNIT
```

L'ajout est plafonné à l'espace libre du VG. Si le tirage est insuffisant pour repasser sous 90 %, le moniteur recalcule le besoin au cycle suivant. La loi de Poisson ne contrôle jamais les temps de création ou de suppression.

## Paramètres

| Variable | Défaut | Rôle |
|---|---:|---|
| `THRESHOLD` | 90 | Seuil de déclenchement |
| `TARGET_USAGE` | 80 | Occupation visée après extension |
| `POISSON_UNIT` | 16 Mio | Unité du tirage d'extension |
| `INTERVAL` | 2 s | Fréquence du moniteur |
| `MIN_MB` / `MAX_MB` | 10 / 100 | Bornes configurables de taille |
| `MAX_FILES` | 100 | Nombre maximal de fichiers actifs |
| `CREATE_INTERVAL` | 0.5 s | Délai entre créations |
| `DELETE_INTERVAL` | 4 s | Délai entre suppressions |

## Vérifications

```bash
sudo lvs
sudo vgs
df -h /mnt/lvm-manager
tail -f logs/history.log
sudo tail -f logs/extension_history.log
```

Le moniteur calcule le pourcentage à partir de la capacité du système de fichiers, et non de l'ancienne capacité du LV. Les appels `lvs` et `vgs` ferment le descripteur du verrou (FD 9), ce qui évite les avertissements `File descriptor 9 leaked`.

