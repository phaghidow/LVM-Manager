# LVM-Manager

بسم الله والصلاة والسلام على رسول الله

Gestionnaire LVM automatique : un programme C remplit plusieurs volumes avec
des fichiers aléatoires, et un script Bash surveille ces volumes et les agrandit
**seulement quand c'est nécessaire**, sans gaspiller de stockage.

Testé sur Red Hat Enterprise Linux 10.3 (VM VMware Workstation).

## Principe

```
disk1.img ── loop ── PV ── vg1 ──┬── lv1 (/mnt/lv1)
                                 └── lv2 (/mnt/lv2)
disk2.img ── loop ── PV ── vg2 ───── lv3 (/mnt/lv3)

        lvm (C)                          monitor.sh (Bash)
 crée / modifie / supprime         mesure l'usage de chaque volume
 des fichiers aléatoires      ──►  et agrandit un LV à partir de 90 %
 dans les 3 volumes                (lvextend -r), sauf si un autre
                                   volume a déjà de la place libre
```

Les « disques » sont de simples fichiers image attachés avec `losetup` : le
projet ne touche **jamais** aux vrais disques de la machine.

## Fichiers

| Fichier | Rôle |
|---|---|
| `setup.sh` | Construit (`create`) ou détruit (`wipe`) le labo LVM de test |
| `lvm.c` | Génère la charge : crée, modifie et supprime des fichiers de taille aléatoire |
| `monitor.sh` | Surveille les volumes, décide d'agrandir ou non, signale un VG plein |

## Prérequis

- Linux avec LVM (`lvm2`), `gcc`, droits `sudo`.
- Sur RHEL : `sudo dnf install -y gcc make lvm2`.
- Optionnel, pour les mesures : `sudo dnf install -y sysstat strace`.

## Utilisation

### 1. Construire le labo

```bash
chmod +x setup.sh monitor.sh
sudo ./setup.sh create
```

Crée deux « disques » de 1 Go, deux groupes (`vg1`, `vg2`) et trois volumes de
300 Mo formatés en ext4, montés dans `/mnt/lv1`, `/mnt/lv2` et `/mnt/lv3`.

Vérification : `lsblk`, `sudo vgs`, `sudo lvs`, `df -h /mnt/lv?`.

### 2. Compiler le générateur de charge

```bash
gcc -Wall -o lvm lvm.c
```

### 3. Lancer (deux terminaux)

Terminal A, le moniteur (root) :

```bash
sudo ./monitor.sh
```

Terminal B, la charge :

```bash
./lvm 50 /mnt/lv1 /mnt/lv2 /mnt/lv3
```

Arguments de `lvm` : `<taille_max_en_Mo> <dossier1> [dossier2 ...]`.
Arrêt : `Ctrl+C` dans chaque terminal.

### 4. Détruire le labo

```bash
sudo ./setup.sh wipe
```

Démonte et supprime les volumes, les groupes et les fichiers image
(confirmation demandée). Après un **redémarrage** de la machine, les
périphériques loop disparaissent : refaire `wipe` puis `create`.

## Réglages de `monitor.sh`

Les réglages se passent par variables d'environnement, sans modifier le script :

```bash
sudo THRESHOLD=90 STEP=128 ROOM=100 INTERVAL=5 ./monitor.sh
```

| Variable | Défaut | Signification |
|---|---|---|
| `THRESHOLD` | 90 | Pourcentage d'usage qui déclenche une décision |
| `STEP` | 256 | Taille d'une extension, en Mo |
| `ROOM` | 128 | Place libre (Mo) qu'un autre volume doit avoir pour « prendre la suite » |
| `INTERVAL` | 5 | Secondes entre deux mesures |

La liste des volumes surveillés est le tableau `TARGETS` en haut du script
(format `VG:LV:POINT_DE_MONTAGE`).

## Fonctionnement

### `monitor.sh`

À chaque cycle, l'état de **tous** les volumes est lu avec seulement trois
commandes (`df`, `lvs`, `vgs`), puis chaque volume est examiné une fois :
le coût d'un cycle est en O(N) pour N volumes.

Quand un volume atteint `THRESHOLD` :

```
un AUTRE volume a au moins ROOM Mo libres ?
 ├─ oui ──► aucune extension (message affiché une fois) : éviter le gaspillage
 └─ non
     le VG a au moins STEP Mo libres ?
      ├─ oui ──► lvextend -L +STEP -r
      └─ non
          le VG a encore de l'espace ?
           ├─ oui ──► lvextend -l +100%FREE -r  (tout le reste)
           └─ non ──► alerte unique : ajouter un disque (pvcreate + vgextend)
```

L'option `-r` agrandit aussi le système de fichiers (`resize2fs`), en ligne.
Le moniteur écrit son PID dans `/tmp/lv_monitor.pid` et le supprime en
sortant.

### `lvm`

- **Création** : dans le dossier qui a le plus de place libre (`statvfs`).
- **Modification** : ajout de données dans le dossier où le fichier existe déjà.
- **Suppression** : toujours autorisée.
- Création et modification **seulement si `monitor.sh` tourne** (test avec
  `kill(pid, 0)` ; `EPERM` signifie que le processus existe).
- Disque plein : message, pause de 3 s, le programme continue.
- Écriture par blocs de 64 Ko, pause de 200 ms entre deux actions.

## Optimisation et consommation

Une boucle de surveillance consomme surtout par ce qu'elle fait **pour rien** :

- le moniteur dort entre deux mesures (`sleep`), sans attente active ;
- 3 commandes externes par cycle, quel que soit le nombre de volumes ;
- l'heure est obtenue avec `printf '%(%T)T'` (intégré à Bash, sans processus) ;
- une extension n'est lancée que si aucun autre volume n'a de place ;
- les messages d'alerte ne sont pas répétés ;
- `lvm` écrit par gros blocs plutôt qu'octet par octet.

### Mesures (VM RHEL 10.3, 4 vCPU, `pidstat`, moyenne sur 30 s)

| Programme | CPU | Mémoire (RSS) | Écriture disque |
|---|---|---|---|
| `monitor.sh` (3 volumes, 5 s) | ≈ 0,1 % d'un cœur | ≈ 3,7 Mo | négligeable |
| `lvm` (3 volumes, 50 Mo max) | ≈ 3,5 % (presque tout en mode système) | ≈ 1,4 Mo | ≈ 23 Mo/s |

Reproduire :

```bash
sudo pidstat -u -r -d -p $(cat /tmp/lv_monitor.pid) 5 6   # moniteur
pidstat -u -r -d -p $(pgrep -x lvm) 5 6                   # générateur de charge
```

Ce sont des indicateurs (CPU, mémoire, entrées/sorties), pas des watts :
moins de CPU, moins de processus lancés et moins d'accès disque se traduisent
par moins d'énergie consommée.

## Limites connues

- Une **modification** reste dans le volume qui contient le fichier : seules
  les créations sont redirigées vers le volume le plus libre.
- Les volumes ne sont **jamais réduits** : réduire un volume ext4 demande de le
  démonter et de réduire le système de fichiers avant le LV, avec un risque de
  perte de données.
- Tant que `lvm` écrit plus vite que le stockage disponible, les volumes finissent
  pleins : la seule solution est alors d'ajouter un disque.
- Le pourcentage affiché par `df` exclut les blocs réservés à root (5 % en
  ext4) : un volume peut donc paraître à 100 % avant d'être réellement plein.
- Testé avec ext4 uniquement.
