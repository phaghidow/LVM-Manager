#!/usr/bin/env bash
set -euo pipefail
for c in gcc make; do command -v "$c" >/dev/null || { echo "Dépendance absente : $c" >&2; exit 1; }; done
mkdir -p logs
[[ -f logs/history.csv ]] || printf 'timestamp,operation,filename,size_mb\\n' > logs/history.csv
echo "Préparation terminée. Aucun disque, PV, VG, LV ou système de fichiers n'a été modifié."
echo "Compiler avec : make"
