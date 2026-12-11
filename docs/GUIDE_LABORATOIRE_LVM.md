# Guide de laboratoire — LVM Manager sur deux disques virtuels

## 1. Architecture

Le laboratoire reprend le principe de main, mais remplace les fichiers disk1.img et disk2.img par les deux disques virtuels dédiés de la VM.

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

- Disque 1 → PV1 → vg1 → lv1 et lv2.
- Disque 2 → PV2 → vg2 → lv3.
- Les trois LV sont en ext4 et montés séparément.
- Les deux VG sont indépendants : les extents libres de vg2 ne peuvent pas étendre lv1/lv2, ni ceux de vg1 étendre lv3.

## 2. Identifier les disques — aucune modification

~~~bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL
sudo pvs
sudo vgs
sudo lvs -a -o +devices
findmnt /
~~~

Repérer les deux disques virtuels ajoutés dans l'hyperviseur. Le nom Linux varie selon le contrôleur. Ne pas le deviner. Ne jamais utiliser le disque système /dev/nvme0n1, ses partitions ou le VG système rhel.

## 3. Préparer les disques physiques

Depuis le dépôt à jour :

~~~bash
cd ~/LVM-Manager
git switch feature/lvm-manager-v1
git pull origin feature/lvm-manager-v1
~~~

Après confirmation des deux chemins exacts :

~~~bash
sudo DISK1=/dev/DEVICE1 DISK2=/dev/DEVICE2 bash scripts/setup-vm-lvm.sh
~~~

Remplacer les valeurs par les chemins exacts de lsblk. Le script exige deux disques distincts de type disque, refuse un disque impliqué dans la racine, monté, déjà PV ou contenant une signature détectée, puis demande la saisie exacte de CREATE-LVM-LAB. Cette étape est destructive pour les deux disques choisis. Les tailles initiales par défaut sont 300 Mio par LV ; LV1_SIZE, LV2_SIZE et LV3_SIZE permettent de les adapter.

## 4. Vérifier les montages et compiler

~~~bash
findmnt /mnt/lv1
findmnt /mnt/lv2
findmnt /mnt/lv3
df -hT /mnt/lv1 /mnt/lv2 /mnt/lv3
sudo pvs
sudo vgs
sudo lvs -a -o +devices
make clean
make
~~~

## 5. Démonstration dans deux terminaux

Terminal 1 — commencer par le mode simulation :

~~~bash
cd ~/LVM-Manager
sudo env THRESHOLD=90 STEP=128 ROOM=100 INTERVAL=2 bash scripts/monitor.sh
~~~

Après validation du comportement, autoriser explicitement les extensions réelles :

~~~bash
sudo env THRESHOLD=90 STEP=128 ROOM=100 INTERVAL=2 ALLOW_LV_EXTEND=YES bash scripts/monitor.sh
~~~

Terminal 2 — générateur C :

~~~bash
cd ~/LVM-Manager
LM_CREATE_RATE=18 LM_DELETE_RATE=1 LM_FILE_MIN_MB=40 LM_FILE_MAX_MB=60 LM_MAX_FILES=100 bash scripts/run-demo.sh
~~~

Creator choisit le volume qui dispose du plus grand espace libre et crée un fichier aléatoire de 40 à 60 Mio. Deleter supprime un fichier géré au hasard parmi les trois volumes. Les deux threads utilisent des délais de Poisson indépendants. Les événements sont affichés et consignés dans logs/history.csv. Arrêter les deux programmes avec Ctrl+C.

## 6. Paramètres Poisson et objectif d'une minute

Pour un taux moyen λ événements/minute, le délai entre événements suit une loi exponentielle de moyenne :

~~~text
E[T] = 60 / λ secondes
~~~

La démonstration utilise 18 créations/minute en moyenne, 1 suppression/minute, des fichiers de 40 à 60 Mio et un maximum de 100 fichiers simultanés. Avec trois LV de 300 Mio, la capacité initiale totale est proche de 900 Mio. Ces réglages visent 90 % d'occupation en environ une minute, sans garantir un délai exact : les tirages aléatoires, les suppressions et les performances de la VM font varier le résultat.

## 7. Décision d'extension

Pour chaque LV ayant atteint 90 %, le moniteur :
1. vérifie si un autre point de montage possède au moins ROOM=100 Mio libres ; si oui, il reporte l'extension ;
2. vérifie l'espace libre du VG propriétaire ;
3. exécute lvextend -r avec un pas de STEP=128 Mio si possible ;
4. attribue le reliquat du VG si celui-ci est inférieur au pas ;
5. signale si le VG n'a plus d'espace libre.

Le moniteur ne réduit aucun LV et ne transfère pas d'extents entre vg1 et vg2. L'option -r étend également ext4.

## 8. Contrôles et nettoyage

~~~bash
tail -n 20 logs/history.csv
df -hT /mnt/lv1 /mnt/lv2 /mnt/lv3
sudo pvs
sudo vgs
sudo lvs -a -o +devices
~~~

Ne pas utiliser setup.sh wipe de main : il concerne les anciennes images loop. Aucune suppression automatique des vrais disques n'est fournie. Toute suppression de LV, VG ou PV doit être préparée séparément après inspection, sauvegarde et confirmation explicite.
