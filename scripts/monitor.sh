#!/usr/bin/env bash
set -euo pipefail
MOUNT_POINT="${LM_MOUNT_POINT:-/mnt/lvm-manager}"; VG="${LM_VG_NAME:-vg_lvm_manager}"; LV="${LM_LV_NAME:-lv_data}"; THRESHOLD="${LM_THRESHOLD_PERCENT:-90}"; STEP="${LM_EXTENSION_GB:-1}"; MAX_GB="${LM_MAX_LV_GB:-20}"; INTERVAL="${LM_MONITOR_INTERVAL:-5}"; ALLOW="${ALLOW_LV_EXTEND:-NO}"
log(){ printf '[%s] %s\\n' "$(date '+%F %T')" "$*"; }
for c in df vgs lvs lvextend mountpoint awk; do command -v "$c" >/dev/null || { echo "Commande absente : $c" >&2; exit 1; }; done
[[ "$THRESHOLD" =~ ^([1-9]?[0-9]|100)$ && "$STEP" =~ ^[1-9][0-9]*$ && "$MAX_GB" =~ ^[1-9][0-9]*$ && "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || { echo "Paramètre numérique invalide." >&2; exit 1; }
[[ "$ALLOW" == YES ]] || log "SIMULATION : extension réelle désactivée (ALLOW_LV_EXTEND=YES requis)."
while true; do
 if ! mountpoint -q "$MOUNT_POINT"; then log "Volume non monté : $MOUNT_POINT"; sleep "$INTERVAL"; continue; fi
 used="$(df -P "$MOUNT_POINT" | awk 'NR==2 {gsub(/%/, "", $5); print $5}')"
 if [[ "$used" =~ ^[0-9]+$ ]] && (( used >= THRESHOLD )); then
  free="$(vgs --noheadings --units g --nosuffix -o vg_free "$VG" 2>/dev/null | awk '{print int($1)}' || true)"; current="$(lvs --noheadings --units g --nosuffix -o lv_size "$VG/$LV" 2>/dev/null | awk '{print int($1)}' || true)"
  if [[ "$free" =~ ^[0-9]+$ && "$current" =~ ^[0-9]+$ ]]; then remain=$((MAX_GB-current)); add="$STEP"; (( add>free )) && add="$free"; (( add>remain )) && add="$remain"
   if (( add>0 )); then if [[ "$ALLOW" == YES ]]; then log "Extension +${add}G demandée."; lvextend -r -L "+${add}G" "$VG/$LV" && df -h "$MOUNT_POINT"; else log "Simulation : lvextend -r -L +${add}G $VG/$LV"; fi; else log "Aucune extension possible (plafond LV ou espace VG)."; fi
  else log "Lecture des tailles VG/LV impossible; vérifier la configuration."; fi
 fi
 sleep "$INTERVAL"
done
