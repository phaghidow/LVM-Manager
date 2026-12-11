#!/bin/bash
# Moniteur mono-LV : extension du volume logique seulement, sans resize XFS.
set -Eeuo pipefail
export LC_ALL=C
VG_NAME=${VG_NAME:-vg_lvm_manager}
LV_NAME=${LV_NAME:-lv_data}
MOUNT_POINT=${MOUNT_POINT:-/mnt/lvm-manager}
THRESHOLD=${THRESHOLD:-90}
EMERGENCY_THRESHOLD=${EMERGENCY_THRESHOLD:-98}
STEP=${STEP:-128}
INTERVAL=${INTERVAL:-2}
POISSON_RATE=${POISSON_RATE:-0.20}
MAX_DELAY=${MAX_DELAY:-10}
PIDFILE=/tmp/lv_monitor.pid
LOCKFILE=/run/lock/lvm-manager-monitor.lock
HISTORY=logs/extension_history.log

if (( EUID != 0 )); then echo "Lance avec sudo."; exit 1; fi
if ! mountpoint -q "$MOUNT_POINT"; then echo "$MOUNT_POINT n'est pas monte."; exit 1; fi
mkdir -p logs
exec 9>"$LOCKFILE"
if ! flock -n 9; then echo "Un moniteur est deja actif."; exit 1; fi
echo $$ > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT
trap 'exit 0' INT TERM

sample_delay() {
  awk -v rate="$POISSON_RATE" -v cap="$MAX_DELAY" -v seed="$RANDOM" 'BEGIN {
    srand(seed); u=rand(); if(u<=0)u=0.000001;
    d=-log(1-u)/rate; if(d>cap)d=cap; printf "%.0f",d
  }'
}
read_usage() {
  local used lv_bytes
  used=$(df -P -B1 "$MOUNT_POINT" | awk 'NR==2 {print $3}')
  lv_bytes=$(lvs --noheadings --units b --nosuffix -o lv_size "/dev/$VG_NAME/$LV_NAME" | awk '{printf "%.0f",$1}')
  [[ "$used" =~ ^[0-9]+$ && "$lv_bytes" =~ ^[0-9]+$ && "$lv_bytes" -gt 0 ]] || return 1
  USED_BYTES=$used; LV_BYTES=$lv_bytes; PERCENT=$((USED_BYTES*100/LV_BYTES))
}
echo "=== Monitor /dev/$VG_NAME/$LV_NAME | seuil $THRESHOLD% | lvextend sans -r ==="
echo "Poisson lambda=$POISSON_RATE/s, delai maximal=$MAX_DELAY s."
pending=0; due=0
while true; do
  if ! read_usage; then echo "[ERROR] Lecture de l'occupation impossible."; sleep "$INTERVAL"; continue; fi
  now=$(date +%s)
  free_mb=$(vgs --noheadings --units m --nosuffix -o vg_free "$VG_NAME" | awk '{printf "%.0f",$1}')
  printf '[%s] usage=%s%% | utilise=%s Mio | LV=%s Mio | VG libre=%s Mio\n' \
    "$(date +%T)" "$PERCENT" "$((USED_BYTES/1048576))" "$((LV_BYTES/1048576))" "$free_mb"

  if (( PERCENT < THRESHOLD )); then pending=0; due=0
  elif (( PERCENT >= EMERGENCY_THRESHOLD )); then pending=1; due=$now
  elif (( pending == 0 )); then
    delay=$(sample_delay); pending=1; due=$((now+delay))
    echo "[POISSON] seuil atteint: attente aleatoire de $delay s avant revalidation."
  fi

  if (( pending == 1 && now >= due )); then
    if read_usage && (( PERCENT >= THRESHOLD )); then
      free_mb=$(vgs --noheadings --units m --nosuffix -o vg_free "$VG_NAME" | awk '{printf "%.0f",$1}')
      if (( free_mb >= STEP )); then
        echo "[EXTEND] usage=$PERCENT% : +$STEP Mio sur le LV (filesystem non modifie)."
        if lvextend -L +"$STEP"M "/dev/$VG_NAME/$LV_NAME"; then
          printf '%s | %s/%s | usage=%s%% | +%sM | lambda=%s\n' \
            "$(date '+%F %T')" "$VG_NAME" "$LV_NAME" "$PERCENT" "$STEP" "$POISSON_RATE" >> "$HISTORY"
        else echo "[ERROR] lvextend a echoue."; fi
      elif (( free_mb > 0 )); then
        echo "[EXTEND] VG: +100%%FREE ($free_mb Mio), LV uniquement."
        if lvextend -l +100%FREE "/dev/$VG_NAME/$LV_NAME"; then
          printf '%s | %s/%s | usage=%s%% | +100%%FREE\n' "$(date '+%F %T')" "$VG_NAME" "$LV_NAME" "$PERCENT" >> "$HISTORY"
        else echo "[ERROR] lvextend a echoue."; fi
      else echo "[ALERT] Aucun espace libre dans $VG_NAME."; fi
    fi
    pending=0; due=0
  fi
  sleep "$INTERVAL"
done
