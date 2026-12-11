# Guide pratique — Laboratoire LVM Manager

Ce guide sert à préparer, tester, présenter puis reconstruire le laboratoire LVM du projet sur une VM RHEL 10.

> **Périmètre de sécurité :** les commandes de création et de nettoyage ci-dessous ciblent exclusivement le disque virtuel dédié `/dev/nvme0n2` (20 Gio), vérifié vide au préalable. Ne remplace jamais ce nom par `/dev/nvme0n1` : ce dernier contient le système RHEL. Avant chaque opération de stockage, relis `lsblk` et vérifie le nom du disque.

## 1. Objectif et architecture

Le programme C crée et supprime des fichiers de manière concurrente sur un système de fichiers monté depuis un volume logique LVM. Le script Bash surveille son occupation et affiche une proposition d'extension.

Architecture de stockage :

```text
Disque dédié /dev/nvme0n2 (20 Gio)
          |
          v
Physical Volume (PV)
          |
          v
Volume Group (VG) : vg_lvm_manager
          |
          v
Logical Volume (LV) : lv_data (10 Gio)
          |
          v
Système de fichiers XFS
          |
          v
Point de montage : /mnt/lvm-manager
          |
          v
Fichiers générés par LVM Manager
```

Dans ce laboratoire, le disque entier est utilisé directement comme PV : il n'est pas nécessaire de créer une partition intermédiaire. C'est acceptable pour un disque virtuel réservé à cet exercice.

## 2. Vérifications préalables (lecture seule)

Se connecter à RHEL puis :

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL
lsblk -f /dev/nvme0n2
sudo wipefs -n /dev/nvme0n2
sudo pvs
sudo vgs
sudo lvs
```

Résultat attendu avant préparation :
- `/dev/nvme0n2` : 20 Gio, sans système de fichiers ni point de montage.
- Le groupe `rhel` reste le groupe système ; il ne doit pas être modifié.
- Le disque système est `/dev/nvme0n1` : ne pas l'utiliser pour ce TP.

Si l'état du disque diffère de ces attentes, arrêter et vérifier avant de continuer.

## 3. Construire la chaîne LVM

Les commandes suivantes modifient le disque dédié. Les exécuter une par une et lire chaque résultat.

### 3.1 Créer le Physical Volume

```bash
sudo pvcreate /dev/nvme0n2
sudo pvs
```

**À expliquer :** le PV initialise le disque afin que LVM puisse gérer son espace en extents.

### 3.2 Créer le Volume Group

```bash
sudo vgcreate vg_lvm_manager /dev/nvme0n2
sudo vgs
```

**À expliquer :** le VG regroupe les ressources des PV et fournit un réservoir d'espace pour les volumes logiques.

### 3.3 Créer le Logical Volume

```bash
sudo lvcreate -L 10G -n lv_data vg_lvm_manager
sudo lvs
sudo vgs
```

**À expliquer :** le LV est le volume logique présenté au système comme un périphérique bloc. Le choix de 10 Gio laisse de l'espace libre dans le VG pour illustrer une extension en simulation.

### 3.4 Créer le système de fichiers et monter le LV

```bash
sudo mkfs.xfs /dev/vg_lvm_manager/lv_data
sudo mkdir -p /mnt/lvm-manager
sudo mount /dev/vg_lvm_manager/lv_data /mnt/lvm-manager
sudo chown rheluser:rheluser /mnt/lvm-manager
```

Vérifier :

```bash
findmnt /mnt/lvm-manager
df -hT /mnt/lvm-manager
```

**À expliquer :** LVM fournit le volume bloc ; XFS organise les fichiers ; le montage rend ce système de fichiers accessible dans l'arborescence Linux.

## 4. Compiler et tester le programme C

Depuis la racine du dépôt :

```bash
cd ~/LVM-Manager
make clean
make
```

Le binaire attendu est `build/lvm-manager`.

Premier lancement contrôlé :

```bash
LM_MOUNT_POINT=/mnt/lvm-manager \
LM_MAX_FILES=3 \
LM_CREATE_RATE=60 \
LM_DELETE_RATE=10 \
./build/lvm-manager
```

- `LM_MOUNT_POINT` choisit le système de fichiers du laboratoire.
- `LM_MAX_FILES=3` limite ce test à trois fichiers ; la limite absolue du programme reste 100.
- Les tailles des fichiers restent comprises entre 10 et 100 Mio.
- Le thread Creator crée les fichiers ; le thread Deleter en supprime certains.
- Arrêter proprement avec **Ctrl+C**. Les fichiers restants sont conservés sur le LV.

Dans un second terminal, observer les fichiers et l'historique :

```bash
ls -lh /mnt/lvm-manager
tail -n 10 logs/history.csv
```

L'historique CSV contient les colonnes `timestamp,operation,filename,size_mb`.

## 5. Démonstration automatique de bout en bout

Une fois le laboratoire monté, il n'est plus nécessaire de lancer séparément la compilation, le programme C et le moniteur.

Depuis la racine du dépôt :

```bash
chmod +x scripts/run-demo.sh
./scripts/run-demo.sh
```

Le lanceur vérifie que `/mnt/lvm-manager` correspond bien à `/dev/vg_lvm_manager/lv_data`, compile le projet, demande les droits administrateur, démarre le moniteur Bash et lance le programme C. Un deuxième terminal affiche les mesures du moniteur en temps réel.

Le lanceur utilise le mode actif uniquement après cette vérification stricte du montage. Le moniteur conserve la simulation par défaut lorsqu'il est exécuté manuellement sans `ALLOW_LV_EXTEND=YES`.

Pour rendre la démonstration visible plus rapidement, le lanceur utilise par défaut un seuil de 40 %, un intervalle de 3 secondes, un taux initial de création de 12 opérations/minute et un taux initial de suppression de 0,5 opération/minute. Le seuil normal du moniteur reste 90 %. Pour utiliser 90 % pendant la démonstration :

```bash
LM_DEMO_THRESHOLD=90 ./scripts/run-demo.sh
```

L'extension est réalisée par pas de 1 Gio, avec un plafond de 20 Gio. Elle n'est possible que si le VG possède l'espace nécessaire et si le plafond du LV n'est pas dépassé. Avec Ctrl+C dans le terminal du programme C, le lanceur arrête également le moniteur. Les fichiers restants et l'historique CSV sont conservés.

Pour examiner les résultats après l'arrêt :

```bash
ls -lh /mnt/lvm-manager
tail -n 10 logs/history.csv
df -hT /mnt/lvm-manager
sudo lvs
sudo vgs
```

### Test manuel en simulation (sans extension réelle)

Pour observer uniquement la décision du moniteur, sans modifier le LV, lancer dans un terminal :

```bash
cd ~/LVM-Manager
sudo env \
LM_MOUNT_POINT=/mnt/lvm-manager \
LM_VG_NAME=vg_lvm_manager \
LM_LV_NAME=lv_data \
LM_THRESHOLD_PERCENT=1 \
LM_MONITOR_INTERVAL=3 \
./scripts/monitor.sh
```

Sans la variable `ALLOW_LV_EXTEND=YES`, le moniteur affiche la commande proposée mais ne modifie pas le stockage. Arrêter avec Ctrl+C.

## 6. Comprendre le code avant la présentation

| Fichier | Rôle à présenter |
|---|---|
| `src/main.c` | Initialisation, signaux, lancement et arrêt propre des threads |
| `src/workers.c` | Threads Creator et Deleter, opérations sur les fichiers |
| `src/core.c` | Configuration, délais exponentiels, lecture/écriture de l'historique CSV |
| `include/lvm_manager.h` | Constantes, structure partagée et prototypes |
| `scripts/monitor.sh` | Surveillance de l'occupation et simulation d'extension |
| `Makefile` | Compilation et nettoyage des fichiers de construction |

Notions à savoir expliquer :
- **Thread POSIX :** fil d'exécution au sein du même processus.
- **Mutex :** protège les données partagées, notamment le compteur de fichiers.
- **Variable de condition :** permet une attente interruptible lors de l'arrêt.
- **Processus de Poisson :** le délai entre événements suit une loi exponentielle ; le taux est estimé à partir des opérations récentes consignées dans le CSV.
- **Historique :** journal des opérations réellement effectuées pendant l'exécution.

## 7. Déroulement conseillé de la présentation

1. Annoncer le besoin : générer une charge de stockage, observer son évolution et automatiser la décision d'extension.
2. Présenter le disque de TP et expliquer PV, VG, LV, XFS et le point de montage.
3. Présenter les trois modules C, le fichier d'en-tête, le Makefile et le moniteur Bash.
4. Depuis la racine du dépôt, lancer une seule commande : `./scripts/run-demo.sh`.
5. Dans le premier terminal, montrer les messages `[CREATE]` et `[DELETE]` des deux threads.
6. Dans le deuxième terminal, montrer le pourcentage d'occupation, le seuil et la décision d'extension.
7. Vérifier l'évolution de la taille du LV avec `sudo lvs` et du système de fichiers avec `df -hT /mnt/lvm-manager`.
8. Arrêter avec Ctrl+C et expliquer que le lanceur arrête également le moniteur.

Le seuil de démonstration est de 40 % par défaut afin de rendre le mécanisme visible plus rapidement. Le seuil normal du moniteur est de 90 % ; il peut être utilisé avec `LM_DEMO_THRESHOLD=90`.

## 8. Nettoyer le laboratoire pour refaire l'exercice

**À faire uniquement lorsque le programme et le moniteur sont arrêtés**, et après avoir vérifié que le montage correspond bien au LV du laboratoire.

### 8.1 Vérifier le montage

```bash
findmnt /mnt/lvm-manager
sudo lvs
sudo vgs
```

Si `findmnt` ne montre pas `/dev/mapper/vg_lvm_manager-lv_data` (ou son équivalent), ne pas poursuivre avant d'avoir compris pourquoi.

### 8.2 Démonter et supprimer le LV de TP

```bash
sudo umount /mnt/lvm-manager
sudo lvremove /dev/vg_lvm_manager/lv_data
sudo vgremove vg_lvm_manager
sudo pvremove /dev/nvme0n2
```

Ces opérations suppriment le système de fichiers et les données du laboratoire sur le disque dédié. Elles ne doivent jamais viser le VG `rhel` ou le disque `/dev/nvme0n1`.

Puis vérifier :

```bash
sudo pvs
sudo vgs
sudo lvs
lsblk -f /dev/nvme0n2
```

Le groupe `vg_lvm_manager` et le LV `lv_data` ne doivent plus apparaître.

### 8.3 Réinitialiser les données de test du dépôt (facultatif)

Après l'arrêt du programme, si l'on souhaite repartir avec un historique vierge :

```bash
cd ~/LVM-Manager
cp logs/history.csv logs/history.csv.backup
rm -f logs/history.csv
```

Au prochain lancement, le programme recréera l'en-tête CSV. La sauvegarde reste dans le dossier `logs`.

### 8.4 Refaire

Reprendre à la section 2, confirmer de nouveau que `/dev/nvme0n2` est le disque de laboratoire, puis répéter les sections 3 à 5.

## 9. Questions possibles du professeur

**Pourquoi LVM ?** Pour abstraire le stockage physique et gérer des volumes logiques plus souplement que des partitions fixes.

**Quelle différence entre PV, VG et LV ?** Le PV est le support initialisé, le VG rassemble l'espace des PV, et le LV est le volume logique créé dans cet espace.

**Pourquoi deux threads ?** Pour exécuter indépendamment les créations et suppressions et illustrer la concurrence.

**Pourquoi un mutex ?** Pour éviter que les deux threads modifient simultanément l'état partagé de manière incohérente.

**Pourquoi un historique CSV ?** Pour conserver une trace simple des opérations et estimer leur fréquence récente.

**Pourquoi la loi de Poisson ?** Elle modélise des événements qui se produisent à des instants aléatoires ; les intervalles associés suivent une loi exponentielle.

**Le moniteur agrandit-il réellement le volume ?** Non, pas dans la configuration de démonstration : il calcule et affiche une proposition. Le mode actif est volontairement désactivé.

**Quelle différence entre LV et système de fichiers ?** Le LV est un périphérique bloc ; XFS est la structure qui permet d'y stocker et d'organiser des fichiers.
