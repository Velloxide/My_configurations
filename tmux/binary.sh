#!/bin/sh
# usage: binary.sh COUNT [SEED]
n=${1:-0}
seed=${2:-0}
case "$n" in ''|*[!0-9]*) exit 0 ;; esac
t=$(date +%s)
awk -v n="$n" -v s="$((t + seed * 7919))" 'BEGIN{
  srand(s)
  for (i = 0; i < n; i++) {
    printf "%d", int(rand() * 2)
    if (i < n - 1) printf " "
  }
}'
