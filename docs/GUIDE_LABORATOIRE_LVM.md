# Guide pratique — Laboratoire LVM Manager

## 1. Objectif et architecture cible

Le laboratoire évolue vers une architecture à **deux disques virtuels**, réunis dans un même Volume Group, puis répartis en **trois Logical Volumes** formatés en ext4.

```text
Disque virtuel 1 (PV1)       Disque virtuel 2 (PV2)
          \                     /
           +--- VG vg_lvm_manager ---+
                      |
             +--------+--------+
             |        |        |
           lv_data1 lv_data2 lv_data3
             ext4     ext4     ext4
```

Les trois LV utilisent une réserve commune d'extents dans le VG. LVM ne « découpe » pas physiquement un disque en trois disques indépendants : les LV sont des volumes logiques construits à partir de l'espace disponible dans le VG.

Lorsqu'un LV a besoin d'espace, la première option est d'utiliser les extents libres du VG. Si le VG est entièrement alloué, il est possible de réduire un LV donneur pour libérer des extents, puis d'agrandir le LV bénéficiaire. Cela exige une réduction sûre du système de fichiers ext4.

## 2. État actuel du dépôt — à lire avant toute commande

La branche `feature/lvm-manager-v1` contient encore le prototype historique à **un seul LV** :

- VG : `vg_lvm_manager`
- LV : `lv_data`
- Montage : `/mnt/lvm-manager`
- Ancien système de fichiers : XFS
- Disque de laboratoire historique : `/dev/nvme0n2`

Les scripts `scripts/monitor.sh` et `scripts/run-demo.sh` ciblent encore cette configuration à un seul LV. Ils ne configurent pas les deux PV et les trois LV. Le générateur C écrit également dans un seul point de montage. La présente mise à jour documente l'architecture cible ; elle ne signifie pas que la migration du stockage ou le gestionnaire multi-LV est déjà exécuté.

**Ne lancez pas les anciennes commandes de préparation ou de nettoyage sur le nouveau montage multi-disque.** Ne supprimez pas le VG existant sans avoir sauvegardé et vérifié les données.

## 3. Identifier les disques de laboratoire

Après avoir ajouté le deuxième disque virtuel dans l'hyperviseur et démarré RHEL :

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL
sudo pvs
sudo vgs
sudo lvs -a -o +devices
```

Repérez les deux disques supplémentaires par leur taille et leur modèle. Les noms Linux peuvent différer selon le contrôleur virtuel : ne supposez pas que le deuxième disque s'appelle `/dev/sda`, `/dev/sdb` ou `/dev/nvme0n3`.

**Règle absolue :** ne jamais initialiser, formater, démonter ou supprimer le disque système `/dev/nvme0n1), ses partitions, ni le VG système `rhel`. Ne poursuivez pas tant que les deux disques dédiés ne sont pas identifiés sans ambiguïté.

## 4. Modèle de stockage prévu

Une fois les disques de laboratoire identifiés et validés, le modèle logique sera :

1. Un PV sur chacun des deux disques dédiés.
2. Un VG nommé `vg_lvm_manager` regroupant ces deux PV.
3. Trois LV nommés `lv_data1`, `lv_data2` et `lv_data3`.
4. Un système de fichiers ext4 sur chaque LV.
5. Un point de montage distinct pour chacun, par exemple `/mnt/lvm-manager/data1`, `/mnt/lvm-manager/data2` et `/mnt/lvm-manager/data3`.

Les tailles initiales des LV doivent être décidées en fonction des tailles réelles des deux disques et de la réserve que l'on souhaite garder libre dans le VG. Aucune taille ni aucun nom de périphérique ne doit être deviné. Les commandes de création seront établies après validation de la sortie de `lsblk`, `pvs` et `vgs).

## 5. Principe de redimensionnement

### 5.1 Agrandir depuis l'espace libre du VG

C'est la méthode à privilégier : si `vgs` indique des extents libres, LVM peut les attribuer au LV bénéficiaire. Le système de fichiers ext4 doit ensuite être agrandi pour exploiter la nouvelle capacité.

### 5.2 Réduire un LV donneur ext4

La réduction d'ext4 est une opération hors ligne. Le principe obligatoire est :

1. Arrêter les applications qui utilisent le volume.
2. Vérifier que les données peuvent tenir dans la nouvelle taille et effectuer une sauvegarde.
3. Démonter le système de fichiers.
4. Exécuter une vérification du système de fichiers.
5. Réduire ext4 avec `resize2fs` à une taille sûre.
6. Réduire le LV avec `lvreduce`, sans jamais descendre sous la taille du système de fichiers.
7. Vérifier le résultat, puis remonter le volume.
8. Affecter les extents libérés au LV bénéficiaire et agrandir son système de fichiers.

**Ne jamais exécuter `lvreduce` avant d'avoir réduit ext4.** Une taille cible incorrecte ou une mauvaise séquence peut entraîner une perte de données. Ne lancez pas de commandes de réduction copiées sans avoir calculé les tailles exactes du système de fichiers et du LV concernés.

### 5.3 Limite de fonctionnement en direct

Le démontage requis par la réduction ext4 implique une interruption d'accès au LV donneur. Le transfert entre LV ne peut donc pas être présenté comme une extension transparente en temps réel. Le futur gestionnaire devra prévoir une procédure contrôlée, avec vérifications, journalisation, sauvegarde et arrêt des opérations qui utilisent le volume donneur.

## 6. État de la démonstration logicielle

Le code actuel conserve :
- deux threads POSIX : Creator et Deleter ;
- un maximum de 100 fichiers simultanés ;
- des fichiers de 10 à 100 Mio ;
- des délais entre opérations suivant une loi de Poisson ;
- un historique CSV dans `logs/history.csv`.

Cependant, le générateur utilise actuellement un seul point de montage et le moniteur Bash surveille le LV historique `lv_data). La gestion des trois points de montage, la sélection d'un LV bénéficiaire/donneur et le redimensionnement ext4 contrôlé restent à implémenter avant de pouvoir tester le scénario multi-LV.

## 7. Vérifications utiles

```bash
cd ~/LVM-Manager
git branch --show-current
git pull origin feature/lvm-manager-v1
make clean
make

lsblk -f
findmnt
sudo pvs
sudo vgs
sudo lvs -a -o +devices
```

La branche attendue est `feature/lvm-manager-v1`. La compilation vérifie le prototype C existant ; elle ne configure ni ne modifie les volumes LVM.

## 8. Nettoyage

Aucune procédure de nettoyage multi-disque n'est fournie à ce stade : les noms des deux PV, les trois LV et les points de montage doivent d'abord être confirmés sur la VM. Ne lancez pas `pvremove`, `vgremove`, `lvremove`, `wipefs` ou une suppression de partition sur la base d'un exemple. Ces opérations peuvent détruire les données. Le disque système et le VG système doivent rester intacts.
