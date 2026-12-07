#!/usr/bin/env bash
# Everything after the load, unattended (resumable: rerun it after a stop):
#   1. record the machine (00_env_info.sh)
#   2. calibrate --reads for every point (04_calibrate_reads.sh)
#   3. all experiments, 3 repetitions (05_run_experiments.sh): E0-E4, E2F, E3F, E5
#   4. lock-wait pass: the multi-threaded configurations again, once, with the
#      mutex wait-time library loaded (into ${RESULTS}_lockstat)
#   5. parse both result sets and pack them into one zip to send back
#
# macOS: keep the Mac plugged in, with the lid open, and run
#   caffeinate -i -s ./scripts/run_all.sh
# (caffeinate keeps it awake). Stop any time with Ctrl-C or `touch $RESULTS/STOP`.
set -euo pipefail
source "$(dirname "$0")/../config/common.sh"
source "$(dirname "$0")/../config/plan.sh"

LOCK_RESULTS="${LOCK_RESULTS:-${RESULTS}_lockstat}"
LOCK_EXPS="${LOCK_EXPS:-E2 E3 E4 E2F E3F}"
t0=$(date +%s)
stamp() { echo "== $(now_iso)  +$(( ($(date +%s) - t0) / 60 )) min: $*"; }

stamp "machine"
"$BASH" "$PROJ/scripts/00_env_info.sh" > /dev/null

stamp "calibration"
"$BASH" "$PROJ/scripts/04_calibrate_reads.sh"

stamp "experiments"
"$BASH" "$PROJ/scripts/05_run_experiments.sh"
[ -e "$RESULTS/STOP" ] && { stamp "stopped (STOP file)"; exit 0; }

stamp "lock-wait pass ($LOCK_EXPS)"
read -r -a lock_exps <<< "$LOCK_EXPS"
LOCKSTAT=1 RESULTS="$LOCK_RESULTS" READS_FILE="$READS_FILE" REPS=1 MIN_THREADS=2 \
  "$BASH" "$PROJ/scripts/05_run_experiments.sh" "${lock_exps[@]}"

stamp "parsing"
python3 "$PROJ/analysis/parse_runs.py" "$RESULTS" | tail -5
python3 "$PROJ/analysis/parse_runs.py" "$LOCK_RESULTS" | tail -5

stamp "packing"
out="$HOME/Desktop/lru_vs_hcc_$(basename "$RESULTS")_$(date +%Y%m%d_%H%M).zip"
[ -d "$HOME/Desktop" ] || out="$PROJ/$(basename "$out")"
(cd "$PROJ" && zip -qr "$out" "$(basename "$RESULTS")" "$(basename "$LOCK_RESULTS")" \
   -x "*/STOP")
stamp "done: $out ($(du -h "$out" | cut -f1)) - send this file back"
