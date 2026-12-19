#!/bin/bash
# usage: run.sh <url> <sessions> <client procs> <seconds> <think s> <outdir> <label>
set -u
url=$1; n=$2; cp=$3; dur=$4; think=$5; out=$6; label=$7
mkdir -p "$out/$label"
per=$(( (n + cp - 1) / cp ))
for i in $(seq 1 $cp); do
  Rscript "$(dirname "$0")/client.R" "$url" $per $dur $think "$out/$label/c$i.csv" $i > "$out/$label/c$i.log" 2>&1 &
done
wait
