# LVM Manager

Projet pédagogique C/POSIX threads + Bash : création et suppression concurrentes de fichiers sur un système de fichiers hébergé dans un volume logique LVM.

## Fonctions
- Threads Creator et Deleter indépendants.
- Délais exponentiels associés à un processus de Poisson; taux calculé sur les événements des 60 dernières secondes, avec valeurs initiales si aucun événement récent.
- Fichiers de 10 à 100 Mo; plafond de 100 fichiers gérés.
- Synchronisation mutex/condition variable; journal CSV.
- Surveillance de l'occupation toutes les 5 secondes, seuil 90% par défaut.
- Extension LVM en simulation par défaut; action réelle seulement avec opt-in explicite.

## Pré-requis
Linux, GCC, GNU Make. Pour le script de surveillance : lvm2, df et mountpoint. Préparer au préalable un système de fichiers de TP dédié et monté, accessible en écriture.

## Compiler et lancer
```bash
chmod +x scripts/*.sh
./scripts/setup.sh
make
LM_MOUNT_POINT=/mnt/lvm-manager ./build/lvm-manager
```
Arrêter avec Ctrl+C. Les fichiers restants sont conservés. Le programme exige un répertoire existant accessible en écriture. Variables : LM_MOUNT_POINT, LM_HISTORY_FILE, LM_CREATE_RATE, LM_DELETE_RATE.

## Surveillance
```bash
./scripts/monitor.sh
``
Variables : LM_MOUNT_POINT, LM_VG_NAME (défaut vg_lvm_manager), LM_LV_NAME (défaut lv_data), LM_THRESHOLD_PERCENT, LM_EXTENSION_GB, LM_MAX_LV_GB, LM_MONITOR_INTERVAL.

Le mode par défaut est une simulation sans modification du stockage. Pour demander une extension réelle :
```bash
sudo env ALLOW_LV_EXTEND=YES ./scripts/monitor.sh
``
À utiliser uniquement dans une VM de TP avec des volumes dédiés, après vérification des noms et sauvegarde des données utiles. `lvextend -r` modifie le stockage. Le script setup ne crée ni ne formate aucun disque/PV/VG/LV.

## Notes
`posix_fallocate` réserve réellement l'espace demandé (fichiers non sparse). Seuls les fichiers dont le nom commence par `lvm_file_` sont gérés. La validation de compilation et le test fonctionnel sur RHEL restent à effectuer dans la VM.
