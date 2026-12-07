#!/usr/bin/env bash
# The instructor's suggestions after the midway report, unattended and resumable
# (rerun it after a stop; finished repetitions are skipped):
#
#   1. E0N, E4N  E0 and E4 at 64 MB with cache_index_and_filter_blocks=false
#   2. E1X       80 and 96 MB at skew 10 (1 and max threads), 128 MB at max threads
#   3. E2M, E3M  a database of SMALL_KEYS (1M) keys in its own data directory, then
#                E2 and E3 with a SMALL_CACHE_MB (1 GB) cache that holds all of it,
#                and their lock-wait pass
#   4. parse everything and pack the new results into one zip
#
# (Suggestion 2, E2/E3 with 8+ cores, is the main run on the 10-core Mac.)
# Needs the main run first: the DB backup, and $RESULTS with reads.tsv and
# calibration/ (E0N/E4N reuse the reads of E0/E4, so they look up the same keys).
#
# macOS: keep the Mac plugged in, lid open, and run
#   caffeinate -i -s ./scripts/run_suggestions.sh
# Stop any time with Ctrl-C (or touch results_mac/STOP); rerun to continue.
set -euo pipefail
source "$(dirname "$0")/../config/common.sh"
source "$(dirname "$0")/../config/plan.sh"

MAIN_RESULTS="$RESULTS"
if [ "$OS" = Darwin ]; then
  SMALL_ROOT="${SMALL_ROOT:-$PROJ/data_1m.noindex}"
else
  SMALL_ROOT="${SMALL_ROOT:-$PROJ/data_1m}"
fi
SMALL_RESULTS="${SMALL_RESULTS:-${MAIN_RESULTS}_1m}"
SMALL_LOCK_RESULTS="${SMALL_RESULTS}_lockstat"

[ -f "$DB_BACKUP.ok" ] || { echo "no backup of the main DB at $DB_BACKUP: run 02_load_db.sh first" >&2; exit 1; }
[ -f "$MAIN_RESULTS/reads.tsv" ] || { echo "no $MAIN_RESULTS/reads.tsv: run run_all.sh (the main run) first" >&2; exit 1; }
[ "$(cd "$SMALL_ROOT/.." 2>/dev/null && pwd)/$(basename "$SMALL_ROOT")" != "$DATA_ROOT" ] || {
  echo "SMALL_ROOT must differ from DATA_ROOT ($DATA_ROOT)" >&2; exit 1; }

t0=$(date +%s)
stamp() { echo "== $(now_iso)  +$(( ($(date +%s) - t0) / 60 )) min: $*"; }
stopped() { [ -e "$MAIN_RESULTS/STOP" ] || [ -e "$SMALL_RESULTS/STOP" ] || [ -e "$SMALL_LOCK_RESULTS/STOP" ]; }

# Raw folders created after this marker are the new results (kept across reruns).
MARK="$MAIN_RESULTS/.suggestions_started"
[ -f "$MARK" ] || touch "$MARK"

# ------------------------------------------------ 1 + 2: on the main 10M-key DB
stamp "calibration for E1X (E0N/E4N reuse the reads of E0/E4)"
cp "$MAIN_RESULTS/reads.tsv" "$MAIN_RESULTS/reads.before_suggestions.tsv.tmp"
"$BASH" "$PROJ/scripts/04_calibrate_reads.sh" $SUGGESTED_EXPERIMENTS
# keep every value the main run used; add only the new points
python3 - "$MAIN_RESULTS/reads.before_suggestions.tsv.tmp" "$MAIN_RESULTS/reads.tsv" <<'EOF'
import sys
old_path, new_path = sys.argv[1:]
def rows(p):
    lines = open(p).read().splitlines()
    return lines[0], {tuple(l.split("\t")[i] for i in (0, 1, 2, 7)): l for l in lines[1:] if l.strip()}
head, old = rows(old_path)
_, new = rows(new_path)
merged = dict(new)
merged.update(old)
with open(new_path, "w") as f:
    f.write(head + "\n" + "".join(merged[k] + "\n" for k in sorted(merged, key=lambda k: (int(k[0]), int(k[1]), float(k[2]), k[3]))))
print(f"reads.tsv: {len(old)} points kept, {len(merged) - len(old)} added")
EOF
rm -f "$MAIN_RESULTS/reads.before_suggestions.tsv.tmp"

stamp "E0N E4N E1X: $REPS repetitions"
"$BASH" "$PROJ/scripts/05_run_experiments.sh" $SUGGESTED_EXPERIMENTS
stopped && { stamp "stopped (STOP file); rerun to continue"; exit 0; }

# ------------------------------------------------ 3: the 1M-key DB
small() {  # run a script against the small DB and its own results folder
  env -u DB_DIR -u DB_BACKUP -u READS_FILE \
    NUM_KEYS="$SMALL_KEYS" DATA_ROOT="$SMALL_ROOT" RESULTS="$SMALL_RESULTS" "$@"
}
if [ ! -f "$SMALL_ROOT/db_backup.ok" ]; then
  stamp "loading $SMALL_KEYS keys into $SMALL_ROOT"
  small "$BASH" "$PROJ/scripts/02_load_db.sh"
fi
small "$BASH" "$PROJ/scripts/00_env_info.sh" > /dev/null

stamp "calibration for E2M E3M (1M keys, ${SMALL_CACHE_MB} MB cache)"
small "$BASH" "$PROJ/scripts/04_calibrate_reads.sh" $SMALL_DB_EXPERIMENTS

stamp "E2M E3M: $REPS repetitions"
small "$BASH" "$PROJ/scripts/05_run_experiments.sh" $SMALL_DB_EXPERIMENTS
stopped && { stamp "stopped (STOP file); rerun to continue"; exit 0; }

stamp "lock-wait pass (E2M E3M)"
env -u DB_DIR -u DB_BACKUP NUM_KEYS="$SMALL_KEYS" DATA_ROOT="$SMALL_ROOT" \
  RESULTS="$SMALL_LOCK_RESULTS" READS_FILE="$SMALL_RESULTS/reads.tsv" \
  LOCKSTAT=1 REPS=1 MIN_THREADS=2 "$BASH" "$PROJ/scripts/05_run_experiments.sh" $SMALL_DB_EXPERIMENTS
stopped && { stamp "stopped (STOP file); rerun to continue"; exit 0; }

# ------------------------------------------------ 4: parse and pack
stamp "parsing"
for r in "$MAIN_RESULTS" "$SMALL_RESULTS" "$SMALL_LOCK_RESULTS"; do
  python3 "$PROJ/analysis/parse_runs.py" "$r" | tail -3
done
for r in "$MAIN_RESULTS" "$SMALL_RESULTS"; do
  python3 "$PROJ/analysis/check_results.py" "$r" > /dev/null || true
done

stamp "packing"
out="$HOME/Desktop/lru_vs_hcc_suggestions_$(date +%Y%m%d_%H%M).zip"
[ -d "$HOME/Desktop" ] || out="$PROJ/$(basename "$out")"
main="$(basename "$MAIN_RESULTS")"
mapfile -t new_raw < <(cd "$PROJ" && find "$main/raw" -mindepth 1 -maxdepth 1 -type d -newer "$MARK" | sort)
(cd "$PROJ" && zip -qr "$out" "$main/csv" "$main/reads.tsv" "$main/progress.log" "$main/calibration" \
   "${new_raw[@]}" "$(basename "$SMALL_RESULTS")" "$(basename "$SMALL_LOCK_RESULTS")" -x "*/STOP")
stamp "done: $out ($(du -h "$out" | cut -f1), ${#new_raw[@]} new configurations on the main DB) - send this file back"
