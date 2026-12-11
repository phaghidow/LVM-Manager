# LVM Manager

Gestionnaire de charge et de surveillance LVM pour RHEL : un programme C utilise deux threads POSIX (Creator/Deleter) avec des délais de Poisson ; un moniteur Bash suit trois systèmes de fichiers et agrandit les LV au seuil configuré.

## Architecture

Deux disques virtuels dédiés sont utilisés directement comme PV, sans fichier image ni périphérique loop :

~~~text
Disque virtuel 1                         Disque virtuel 2
      │                                       │
     PV1                                     PV2
      │                                       │
     vg1                                     vg2
   ┌──┴──┐                                    │
  lv1   lv2                                  lv3
   │     │                                    │
/mnt/lv1 /mnt/lv2                           /mnt/lv3
~~~

vg1 et vg2 sont indépendants. lv1 et lv2 partagent les extents de vg1 ; lv3 utilise ceux de vg2. L'espace libre de vg2 ne peut pas étendre un LV de vg1, et inversement.

## Fichiers

| Fichier | Rôle |
|---|---|
| scripts/setup-vm-lvm.sh | Prépare les deux disques physiques de la VM après confirmation explicite |
| src/main.c | Vérifie les trois montages et démarre les threads |
| src/workers.c | Creator choisit le montage ayant le plus d'espace libre ; Deleter supprime un fichier géré au hasard |
| src/core.c | Configuration, délais exponentiels de Poisson et historique CSV |
| scripts/monitor.sh | Surveille les 3 LV et exécute lvextend -r si les conditions sont réunies |
| scripts/run-demo.sh | Compile et lance le générateur C ; le moniteur se lance dans l'autre terminal |

## 1. Identifier les disques de la VM

~~~bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL
sudo pvs
sudo vgs
sudo lvs -a -o +devices
~~~

Identifier les deux disques ajoutés dans VMware par leur taille, modèle et état. Ne pas deviner leurs noms. Le disque système /dev/nvme0n1 ne doit jamais être utilisé comme disque de laboratoire. Le VG système rhel doit rester intact.

## 2. Préparer les deux disques

Après avoir confirmé les noms exacts des deux disques dédiés :

~~~bash
sudo DISK1=/dev/DEVICE1 DISK2=/dev/DEVICE2 bash scripts/setup-vm-lvm.sh
~~~

Remplacer les exemples par les vrais chemins. Le script vérifie que les disques sont distincts, non montés, non utilisés comme PV et non impliqués dans le système de fichiers racine. Il demande de saisir CREATE-LVM-LAB avant toute initialisation. Cette opération efface les signatures et données des deux disques sélectionnés. Ne confirmer qu'après vérification de lsblk.

Par défaut, le script crée trois LV de 300 Mio : vg1/lv1 sur /mnt/lv1, vg1/lv2 sur /mnt/lv2 et vg2/lv3 sur /mnt/lv3. Les tailles peuvent être ajustées avec LV1_SIZE, LV2_SIZE et LV3_SIZE.

## 3. Compiler

~~~bash
cd ~/LVM-Manager
git switch feature/lvm-manager-v1
git pull origin feature/lvm-manager-v1
make clean
make
~~~

## 4. Lancer la démonstration dans deux terminaux

Vérifier d'abord les trois montages :

~~~bash
findmnt /mnt/lv1
findmnt /mnt/lv2
findmnt /mnt/lv3
df -hT /mnt/lv1 /mnt/lv2 /mnt/lv3
sudo lvs -a -o +devices
sudo vgs
~~~

Terminal 1 — moniteur Bash, en simulation par défaut :

~~~bash
cd ~/LVM-Manager
sudo env THRESHOLD=90 STEP=128 ROOM=100 INTERVAL=2 bash scripts/monitor.sh
~~~

Après validation des montages et du comportement, les extensions réelles peuvent être autorisées explicitement :

~~~bash
sudo env THRESHOLD=90 STEP=128 ROOM=100 INTERVAL=2 ALLOW_LV_EXTEND=YES bash scripts/monitor.sh
~~~

Terminal 2 — générateur C :

~~~bash
cd ~/LVM-Manager
LM_CREATE_RATE=18 LM_DELETE_RATE=1 LM_FILE_MIN_MB=40 LM_FILE_MAX_MB=60 LM_MAX_FILES=100 bash scripts/run-demo.sh
~~~

Arrêter chaque programme avec Ctrl+C dans son terminal.

## 5. Threads, loi de Poisson et objectif d'une minute

Le générateur possède deux threads indépendants :
- Creator : attend un délai exponentiel, puis crée un fichier de 40 à 60 Mio dans le montage ayant le plus d'espace disponible.
- Deleter : attend son propre délai exponentiel, puis supprime aléatoirement un fichier créé par le projet parmi les trois montages.

Le délai inter-événement suit une loi exponentielle de moyenne 60/λ secondes, où λ est le taux moyen par minute. Réglages de démonstration : création 18 fichiers/minute, suppression 1 fichier/minute, taille 40 à 60 Mio, maximum 100 fichiers simultanés.

Avec trois LV initiaux de 300 Mio, la capacité totale est d'environ 900 Mio. Ces paramètres visent une occupation proche du seuil de 90 % en environ une minute. Ce temps est statistique et non garanti : les tirages de Poisson, l'espace déjà utilisé, les suppressions et les performances du stockage influencent le résultat. Le moniteur mesure toutes les deux secondes.

## 6. Règle d'extension

Quand un LV atteint 90 %, le moniteur vérifie d'abord si un autre point de montage a au moins ROOM=100 Mio libres. Si oui, il diffère l'extension, car le Creator peut encore y placer de nouveaux fichiers. Sinon, il utilise les extents libres du VG propriétaire : extension de STEP=128 Mio avec lvextend -r, utilisation du reliquat avec lvextend -l +100%FREE -r, ou alerte si le VG est vide d'extents libres.

L'option -r agrandit également ext4. Le moniteur ne réduit jamais un LV et ne transfère jamais des extents entre vg1 et vg2.

## 7. Historique et sécurité

~~~bash
tail -n 20 logs/history.csv
df -hT /mnt/lv1 /mnt/lv2 /mnt/lv3
sudo pvs
sudo vgs
sudo lvs -a -o +devices
~~~

Le CSV conserve l'horodatage, l'opération, le nom du fichier, sa taille et son point de montage. Ne jamais sélectionner le disque système ni ses partitions. Ne pas utiliser l'ancien setup.sh de main : il concerne les images loop. Le moniteur est en simulation tant que ALLOW_LV_EXTEND=YES n'est pas explicitement fourni.
