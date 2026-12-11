# Guide pratique — LVM Manager avec deux disques virtuels

## 1. Architecture du laboratoire

Le laboratoire reprend l'architecture de la branche `main`, mais remplace les fichiers image loop par les **deux disques virtuels dédiés de la VM**.

```text
Disque virtuel 1                         Disque virtuel 2
      │                                       │
     PV1                                     PV2
      │                                       │
     vg1                                     vg2
   ┌──┴──┐                                    │
  lv1   lv2                                  lv3
   │     │                                    │
/mnt/lv1 /mnt/lv2                           /mnt/lv3
```

- Le premier disque forme `PV1`, membre de `vg1`. Ce VG contient `lv1` et `lv2`.
- Le deuxième disque forme `PV2`, membre de `vg2`. Ce VG contient `lv3`.
- Les trois LV sont formatés en ext4 et montés séparément.

Ce n'est **pas** un VG unique contenant trois LV. Les deux VG sont indépendants.

## 2. Différence avec la branche main

Dans `main`, `setup.sh` crée deux fichiers `disk1.img` et `disk2.img`, les attache à des périphériques loop, puis construit `vg1` et `vg2`. Pour la VM, le principe est le même, mais les PV doivent être créés sur les deux disques virtuels supplémentaires.

**Ne lance pas `setup.sh create` ni `setup.sh wipe` de la branche main sur la VM** : ces commandes gèrent des fichiers image loop, pas les disques virtuels dédiés que nous voulons utiliser.

## 3. Identifier les deux disques dédiés

Dans RHEL, exécuter uniquement les commandes d'inspection :

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL
sudo pvs
sudo vgs
sudo lvs -a -o +devices
```

Identifier les deux disques ajoutés dans l'hyperviseur en comparant leur taille, modèle, type et état. Les noms Linux peuvent varier (par exemple `/dev/sdX` ou `/dev/nvmeXnY`) : ne pas les deviner.

**Protection du système :** ne jamais lancer `pvcreate`, `wipefs`, `mkfs`, `vgcreate`, `vgremove` ou `pvremove` sur le disque système `/dev/nvme0n1), ses partitions, ou le VG système `rhel`. Ne pas poursuivre tant que les deux disques de laboratoire ne sont pas identifiés sans ambiguïté.

## 4. Construction LVM prévue

Après validation des deux périphériques exacts et de leurs tailles, le laboratoire sera construit avec cette correspondance :

| Disque dédié | PV | VG | LV | Montage |
|---|---|---|---|---|
| Disque virtuel 1 | PV1 | vg1 | lv1 | /mnt/lv1 |
| Disque virtuel 1 | PV1 | vg1 | lv2 | /mnt/lv2 |
| Disque virtuel 2 | PV2 | vg2 | lv3 | /mnt/lv3 |

Les tailles initiales des LV et la réserve libre de chaque VG seront fixées après inspection de la capacité réelle des disques. Ne pas réutiliser les tailles d'images de 1 Gio du laboratoire de `main` sans vérifier les disques réels.

## 5. Comportement attendu du moniteur

Le moniteur observe les trois systèmes de fichiers et l'espace libre de chaque VG.

Réglages historiques du moniteur de `main` :
- `THRESHOLD=90` : seuil d'occupation ;
- `STEP=256` : taille du pas d'extension en Mio ;
- `ROOM=128` : espace libre minimum qu'un autre point de montage doit posséder pour reporter une extension ;
- `INTERVAL=5` : délai entre deux mesures.

Lorsqu'un LV atteint le seuil :

1. Le moniteur cherche si un autre des trois points de montage dispose d'au moins `ROOM` Mio libres. Si oui, il reporte l'extension de ce LV.
2. Sinon, il examine l'espace libre du VG auquel appartient ce LV.
3. Si le VG possède au moins `STEP` Mio libres, il exécute une extension de ce pas avec `lvextend -r).
4. Si le VG possède un reliquat inférieur au pas, il peut attribuer ce reliquat au LV avec `lvextend -l +100%FREE -r`.
5. Si le VG n'a plus d'extents libres, il affiche une alerte : il faut ajouter de la capacité à ce VG.

**À retenir :** `ROOM` compare l'espace libre des systèmes de fichiers pour éviter de gaspiller de la capacité lorsque le générateur peut écrire ailleurs. Ce n'est pas un transfert d'extents entre les deux VG. L'espace de `vg2` ne peut pas étendre directement un LV de `vg1`, et inversement. Le mécanisme de la branche `main` ne réduit jamais les LV.

## 6. Comportement attendu du générateur C

Le générateur de `main` accepte plusieurs points de montage :

```text
./lvm <taille_max_en_Mo> /mnt/lv1 /mnt/lv2 /mnt/lv3
```

- Création : choisit le point de montage ayant le plus d'espace disponible.
- Modification : écrit dans le volume qui contient déjà le fichier.
- Suppression : peut supprimer un fichier existant.
- La création et la modification sont autorisées lorsque le moniteur est actif.

La version C de `feature/lvm-manager-v1` est différente : elle utilise deux threads POSIX, un historique CSV, et une configuration actuelle à un seul point de montage. L'adaptation multi-montage devra être faite avant de lancer le scénario complet sur les trois LV.

## 7. État actuel de la branche feature

À ce stade, `scripts/monitor.sh` et `scripts/run-demo.sh` de `feature/lvm-manager-v1` ciblent encore l'ancien LV `vg_lvm_manager/lv_data` monté sur `/mnt/lvm-manager`. Ils ne surveillent pas encore `vg1/lv1`, `vg1/lv2` et `vg2/lv3`.

Les documents décrivent ici l'architecture cible ; ils ne signifient pas que les scripts ou les disques de la VM ont déjà été migrés. Ne lancez pas le moniteur en mode actif sur cette nouvelle architecture tant que le code n'a pas été adapté et vérifié.

## 8. Contrôles après préparation

Lorsque le laboratoire aura été construit :

```bash
findmnt /mnt/lv1
findmnt /mnt/lv2
findmnt /mnt/lv3
df -hT /mnt/lv1 /mnt/lv2 /mnt/lv3
sudo pvs
sudo vgs
sudo lvs -a -o +devices
```

Vérifier que `lv1` et `lv2` appartiennent à `vg1`, que `lv3` appartient à `vg2), et que chaque LV est monté sur le point attendu.

## 9. Nettoyage

Aucune commande de nettoyage des vrais disques n'est fournie dans ce guide. Le nettoyage doit être préparé uniquement après inspection des sorties LVM et confirmation explicite des périphériques et volumes concernés. Ne pas lancer les commandes `wipe` de l'ancien `setup.sh` sur les disques de la VM.
