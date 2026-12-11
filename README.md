# LVM Manager

Gestionnaire LVM automatique en C/POSIX threads et Bash : génération concurrente de fichiers, surveillance de l'occupation et extension du volume logique lorsque le seuil est atteint.

## Architecture

- src/main.c : initialisation, synchronisation, configuration affichée et arrêt propre des threads.
- src/workers.c : threads Creator et Deleter, allocation des fichiers et journalisation.
- src/core.c : configuration, délais exponentiels du processus de Poisson et historique CSV.
- scripts/monitor.sh : mesure de l'occupation, vérification du VG/LV et extension LVM.
- scripts/run-demo.sh : compilation et lancement dans deux terminaux.

Le projet conserve deux threads POSIX, des fichiers de 10 à 100 Mio configurables dans cette plage, un maximum absolu de 100 fichiers et un historique dans logs/history.csv.

## Laboratoire

Le disque dédié /dev/nvme0n2 alimente le VG vg_lvm_manager, qui contient le LV lv_data (10 Gio initialement), formaté en XFS et monté sur /mnt/lvm-manager.
Le lanceur compare le périphérique réellement monté au LV attendu et vérifie les métadonnées avec sudo lvs et sudo vgs. Il ne cible jamais le VG système rhel.

## Démonstration dans deux terminaux

Depuis la racine du dépôt, lancer :

    bash scripts/run-demo.sh

Le terminal initial affiche les paramètres et les opérations des threads C. Un deuxième terminal affiche le moniteur Bash : occupation XFS, taille du LV, espace libre du VG, seuil atteint et résultat de lvextend -r.

Le seuil par défaut est 90 %. L'extension se fait par pas de 1 Gio et le plafond par défaut est de 20 Gio. Ctrl+C dans le terminal C arrête également le moniteur. Les fichiers restants et l'historique sont conservés.

## Paramètres de démonstration

| Variable | Défaut | Rôle |
|---|---:|---|
| LM_DEMO_THRESHOLD | 90 | Seuil d'extension (%) |
| LM_EXTENSION_GB | 1 | Pas d'extension (Gio) |
| LM_MAX_LV_GB | 20 | Plafond LV (Gio) |
| LM_MONITOR_INTERVAL | 2 | Fréquence de mesure (secondes) |
| LM_CREATE_RATE | 120 | Taux moyen de création (fichiers/minute) |
| LM_DELETE_RATE | 1 | Taux moyen de suppression (fichiers/minute) |
| LM_MAX_FILES | 100 | Nombre maximal de fichiers |
| LM_FILE_MIN_MB | 99 | Taille minimale (Mio) |
| LM_FILE_MAX_MB | 100 | Taille maximale (Mio) |

Les délais entre opérations suivent une loi exponentielle associée au processus de Poisson. Les taux configurent une moyenne, pas une cadence fixe. Avec 120 créations/minute, 1 suppression/minute et des fichiers de 99 à 100 Mio, le seuil de 90 % est visé en environ une minute sur le LV de laboratoire actuellement étendu à 11 Gio. Ce délai est indicatif : il dépend des tirages de Poisson, de l'espace déjà utilisé et des performances du disque.

Exemple pour ralentir la génération et augmenter les suppressions :

    LM_CREATE_RATE=60 LM_DELETE_RATE=2 LM_FILE_MIN_MB=50 LM_FILE_MAX_MB=80 bash scripts/run-demo.sh

## Mode simulation

Le moniteur lancé manuellement reste en simulation par défaut. Sans ALLOW_LV_EXTEND=YES, il affiche la décision sans modifier le stockage.

## Vérification

    ls -lh /mnt/lvm-manager
    tail -n 10 logs/history.csv
    df -hT /mnt/lvm-manager
    sudo lvs
    sudo vgs

Le CSV contient timestamp,operation,filename,size_mb.
