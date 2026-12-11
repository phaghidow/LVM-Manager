# LVM Manager

Projet pédagogique en C/POSIX threads et Bash : création et suppression concurrentes de fichiers dans un système de fichiers hébergé sur un volume logique LVM.

## Documentation

- [Guide pratique du laboratoire LVM et de la présentation](docs/GUIDE_LABORATOIRE_LVM.md) : préparation, tests, démonstration, nettoyage et reconstruction du laboratoire.

## Architecture compacte

- \`src/main.c\` : initialisation, synchronisation et arrêt propre.
- \`src/workers.c\` : les deux threads Creator et Deleter.
- \`src/core.c\` : configuration, délais de Poisson et historique CSV.
- \`include/lvm_manager.h\` : interface commune.
- \`scripts/monitor.sh\` : surveillance de l'occupation et simulation d'extension LVM.

Les modules connexes sont regroupés en **3 fichiers C et 1 script Bash**. Le Makefile crée automatiquement le dossier \`build/\`; le script de préparation séparé n'est donc plus nécessaire.

## Fonctionnalités

- Deux threads POSIX : création et suppression.
- Délais exponentiels du processus de Poisson; taux estimé à partir des événements des 60 dernières secondes.
- Fichiers de 10 à 100 Mo, plafond dur de 100 fichiers.
- Le paramètre \`LM_MAX_FILES\` permet uniquement de réduire ce plafond pour les essais (1 à 100).
- Synchronisation par mutex et variable de condition; attente bloquante au lieu d'une boucle de scrutation.
- Historique CSV des opérations.
- Surveillance du point de montage; seuil de 90 % par défaut.
- Extension LVM en simulation par défaut.

## Pré-requis

Linux, GCC, GNU Make. Pour la surveillance : \`lvm2\`, \`df\`, \`mountpoint\`, \`findmnt\` et les utilitaires GNU usuels.

## Compilation

Depuis la racine du dépôt :

\`\`\`bash
make clean
make
\`\`\`

Le binaire sera créé dans \`build/lvm-manager\`.

## Premier test prudent (sans volume LVM)

Ce test utilise un dossier ordinaire dans le répertoire personnel, limite le programme à deux fichiers et conserve les tailles nominales de 10 à 100 Mo. Vérifier d'abord l'espace disque disponible.

\`\`\`bash
mkdir -p "$HOME/lvm-manager-test"
LM_MOUNT_POINT="$HOME/lvm-manager-test" \\
LM_MAX_FILES=2 \\
LM_CREATE_RATE=30 \\
LM_DELETE_RATE=0.5 \\
./build/lvm-manager
\`\`\`

Arrêter avec Ctrl+C. Les fichiers restants ne sont pas supprimés automatiquement. Pour les retirer après avoir arrêté le programme, vérifier le contenu du dossier de test avant de supprimer uniquement les fichiers \`lvm_file_*.dat\` créés par ce projet.

## Lancement sur le point de montage de TP

Préparer et monter manuellement un système de fichiers de TP dédié, puis :

\`\`\`bash
LM_MOUNT_POINT=/mnt/lvm-manager ./build/lvm-manager
\`\`\`

Dans un autre terminal, le moniteur démarre en simulation :

\`\`\`bash
sudo env LM_MOUNT_POINT=/mnt/lvm-manager ./scripts/monitor.sh
\`\`\`

Le moniteur doit être lancé avec sudo pour lire les métadonnées LVM. Il ne modifie pas le stockage par défaut. Les tailles sont comparées en octets et le script ne propose que des pas complets compatibles avec l'espace libre du VG et le plafond LV. En mode actif, il exige l'opt-in explicite \`ALLOW_LV_EXTEND=YES\`, les privilèges administrateur et vérifie que le point de montage correspond exactement au LV indiqué. Ne l'utiliser que sur des volumes de TP dédiés, après avoir vérifié les noms VG/LV et les données présentes.

## Variables

- \`LM_MOUNT_POINT\` : répertoire cible (défaut \`/mnt/lvm-manager\`).
- \`LM_HISTORY_FILE\` : fichier CSV (défaut \`logs/history.csv\`).
- \`LM_CREATE_RATE\`, \`LM_DELETE_RATE\` : taux initiaux par minute.
- \`LM_MAX_FILES\` : plafond d'essai entre 1 et 100; ne peut jamais dépasser 100.
- \`LM_VG_NAME\`, \`LM_LV_NAME\` : noms du groupe et du volume logiques.
- \`LM_THRESHOLD_PERCENT\`, \`LM_EXTENSION_GB\`, \`LM_MAX_LV_GB\`, \`LM_MONITOR_INTERVAL\` : paramètres du moniteur.

Le dossier parent d'un chemin \`LM_HISTORY_FILE\` personnalisé doit déjà exister.
