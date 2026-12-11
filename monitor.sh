#!/bin/bash
# Surveille le systeme de fichiers et etend LV + FS a partir de 90%.
# Poisson sert uniquement a calculer la quantite a ajouter.
set -Eeuo pipefail
export LC_ALL=C
VG_NAME=${VG_NAME:-vg_lvm_manager}
LV_NAME=${LV_NAME:-lv_data}
MOUNT_POINT=${MOUNT_POINT:-/mnt/lvm-manager}
THRESHOLD=${THRESHOLD:-90}
TARGET_USAGE=${TARGET_USAGE:-80}
POISSON_UNIT=${POISSON_UNIT:-16}
INTERVAL=${INTERVAL:-2}
PIDFILE=/tmp/lv_monitor.pid
LOCKFILE=/run/lock/lvm-manager-monitor.lock
HISTORY=logs/extension_history.log
MIB=1048576

if (( EUID != 0 )); then echo "Lance avec sudo."; exit 1; fi
if ! mountpoint -q "$MOUNT_POINT"; then echo "[FATAL] $MOUNT_POINT n'est pas monte."; exit 1; fi
if (( THRESHOLD <= 0 || THRESHOLD >= 100 || TARGET_USAGE <= 0 || TARGET_USAGE >= THRESHOLD || POISSON_UNIT <= 0 || INTERVAL <= 0 )); then
  echo "[FATAL] Parametres invalides : 0 < TARGET_USAGE < THRESHOLD < 100."; exit 1
fi
mkdir -p logs
exec 9>"$LOCKFILE"
if ! flock -n 9; then echo "Un moniteur est deja actif."; exit 1; fi
echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT
trap 'exit 0' INT TERM

read_state() {
  local used fs_size lv_size
  read -r fs_size used < <(df -P -B1 "$MOUNT_POINT" | awk 'NR==2 {print $2, $3}')
  lv_size=$(lvs --noheadings --units b --nosuffix -o lv_size "/dev/$VG_NAME/$LV_NAME" 9>&- | awk '{printf "%.0f",$1}')
  [[ "$used" =~ ^[0-9]+$ && "$fs_size" =~ ^[0-9]+$ && "$lv_size" =~ ^[0-9]+$ && "$fs_size" -gt 0 && "$lv_size" -gt 0 ]] || return 1
  USED_BYTES=$used; FS_BYTES=$fs_size; LV_BYTES=$lv_size
  PERCENT=$((USED_BYTES * 100 / FS_BYTES))
}
sample_poisson() {
  awk -v lambda="$1" -v seed="$RANDOM" '
    function poisson_one(l, limit, p, k) {
      limit=exp(-l); p=1; k=0
      do { k++; p*=rand() } while (p>limit)
      return k-1
    }
    BEGIN {
      srand(seed); total=0
      while (lambda>0) {
        part=(lambda>30 ? 30 : lambda)
        total+=poisson_one(part)
        lambda-=part
      }
      printf "%.0f\n", total
    }'
}
echo "=== Monitor /dev/$VG_NAME/$LV_NAME | seuil=$THRESHOLD% | cible=$TARGET_USAGE% ==="
echo "Poisson calcule uniquement la quantite d'extension; lvextend -r agrandit LV + systeme de fichiers."
while true; do
  if ! read_state; then
    echo "[ERROR] Lecture de l'occupation ou de la taille du LV impossible."
    sleep "$INTERVAL"; continue
  fi
  free_bytes=$(vgs --noheadings --units b --nosuffix -o vg_free "$VG_NAME" 9>&- | awk '{printf "%.0f",$1}')
  [[ "$free_bytes" =~ ^[0-9]+$ ]] || { echo "[ERROR] Lecture de l'espace libre du VG impossible."; sleep "$INTERVAL"; continue; }
  free_mb=$((free_bytes / MIB))
  printf '[%s] utilisation=%s%% | utilise=%s Mio | FS=%s Mio | LV=%s Mio | VG libre=%s Mio\n' \
    "$(date +%T)" "$PERCENT" "$((USED_BYTES / MIB))" "$((FS_BYTES / MIB))" "$((LV_BYTES / MIB))" "$free_mb"
  if (( PERCENT >= THRESHOLD )); then
    target_bytes=$(( (USED_BYTES * 100 + TARGET_USAGE - 1) / TARGET_USAGE ))
    needed_bytes=$(( target_bytes > FS_BYTES ? target_bytes - FS_BYTES : MIB ))
    needed_mb=$(( (needed_bytes + MIB - 1) / MIB ))
    (( needed_mb < 1 )) && needed_mb=1
    lambda=$(awk -v need="$needed_mb" -v unit="$POISSON_UNIT" 'BEGIN {printf "%.6f", need/unit}')
    n=$(sample_poisson "$lambda")
    (( n < 1 )) && n=1
    raw_mb=$((n * POISSON_UNIT))
    proposed_mb=$raw_mb
    if (( free_mb <= 0 )); then
      echo "[ALERT] VG sans espace libre."
    else
      (( proposed_mb > free_mb )) && proposed_mb=$free_mb
      echo "[POISSON] besoin=${needed_mb} Mio | lambda=${lambda} | N=${n} | tire=${n}x${POISSON_UNIT}=${raw_mb} Mio | disponible=${free_mb} Mio | ajoute=${proposed_mb} Mio"
      echo "[EXTEND] Seuil ${PERCENT}% atteint : lvextend -r."
      if lvextend -r -L +"${proposed_mb}"M "/dev/$VG_NAME/$LV_NAME" 9>&-; then
        printf '%s | %s/%s | usage=%s%% | besoin=%sM | lambda=%s | N=%s | extension=%sM | cible=%s%%\n' \
          "$(date '+%F %T')" "$VG_NAME" "$LV_NAME" "$PERCENT" "$needed_mb" "$lambda" "$n" "$proposed_mb" "$TARGET_USAGE" >> "$HISTORY"
      else
        echo "[ERROR] lvextend -r a echoue."
      fi
    fi
  fi
  sleep "$INTERVAL"
done
