#!/usr/bin/env bash
# Bulk-load the database once, verify it, and back it up (setup doc, "Workload").
#
#   filluniquerandom  10M keys (64 B keys, 440 B values) -> ~5 GB tree
#   flush             the WAL is disabled, so the last memtable must be flushed
#                     explicitly; otherwise it is only flushed when the DB
#                     closes, after waitforcompaction has already returned
#   waitforcompaction wait until all compactions are finished
#   levelstats, stats print the final shape of the LSM tree
#
# Then: verify the tree (scripts/verify_db.sh), copy it to $DB_BACKUP, and
# measure the random 4 KB read latency of the disk with direct I/O.
# Every measurement run restores $DB_DIR from that backup.
set -euo pipefail
source "$(dirname "$0")/../config/common.sh"

mkdir -p "$RESULTS/load" "$DATA_ROOT"
need=$(( (NUM_KEYS * 504 / 1000000000 + 1) * 2 + 2 ))
if [ "$OS" = Darwin ]; then
  dev=$(df "$DATA_ROOT" | awk 'NR==2{print $1}')
  if ! mount | awk -v d="$dev" '$1==d' | grep -q apfs; then
    echo "WARNING: $DATA_ROOT is not on APFS; restores will be full copies instead of clones" >&2
  fi
  avail=$(df -g "$DATA_ROOT" | awk 'NR==2{print $4}')
else
  fs=$(df -T "$DATA_ROOT" | awk 'NR==2{print $2}')
  case "$fs" in
    ext4|xfs) ;;
    *) echo "WARNING: $DATA_ROOT is on '$fs'; direct I/O needs ext4 or xfs" >&2 ;;
  esac
  avail=$(df -BG --output=avail "$DATA_ROOT" | tail -1 | tr -dc '0-9')
fi
if [ "$avail" -lt "$need" ]; then
  echo "ERROR: need about ${need} GB free in $DATA_ROOT, only ${avail} GB available" >&2; exit 1
fi
if [ "$(ulimit -n)" != unlimited ] && [ "$(ulimit -n)" -lt 10000 ]; then
  echo "ERROR: open-file limit is $(ulimit -n); ~5,200 SST files stay open (ulimit -n 65536)" >&2; exit 1
fi
if [ "$OS" = Darwin ]; then
  # Keep Time Machine away from the 10 GB of data (no effect if it is off).
  tmutil addexclusion "$DATA_ROOT" >/dev/null 2>&1 || true
fi

rm -rf "$DB_DIR" "$DB_BACKUP" "$DB_BACKUP.ok"
mkdir -p "$DB_DIR"

LOAD_CACHE_FLAGS=(  # the cache barely matters for the load, but is still set explicitly
  --cache_type=lru_cache
  --cache_size=$((64 * MB))
  --cache_numshardbits=6
  --cache_high_pri_pool_ratio=0.5
)
cmd=("$DB_BENCH" --db="$DB_DIR" "${COMMON_FLAGS[@]}" "${LOAD_CACHE_FLAGS[@]}"
     --use_existing_db=false --threads=1
     --benchmarks=filluniquerandom,flush,waitforcompaction,levelstats,stats)
printf '%q ' "${cmd[@]}" > "$RESULTS/load/load.cmd"; echo >> "$RESULTS/load/load.cmd"
echo "loading $NUM_KEYS keys into $DB_DIR ..."
time_prefix=()
[ "$OS" = Darwin ] && time_prefix=(/usr/bin/time -l)
python3 "$PROJ/analysis/rusage_run.py" "$RESULTS/load/load.rusage.json" "$RESULTS/load/load.log" \
  ${time_prefix[@]+"${time_prefix[@]}"} "${cmd[@]}"
cp "$(latest_options "$DB_DIR")" "$RESULTS/load/load.OPTIONS"
gzip -c "$DB_DIR/LOG" > "$RESULTS/load/load.LOG.gz"
grep -E "^filluniquerandom|waitforcompaction" "$RESULTS/load/load.log" || true

"$BASH" "$PROJ/scripts/verify_db.sh"

echo "backing up to $DB_BACKUP ..."
copy_db "$DB_DIR" "$DB_BACKUP"
python3 - "$DB_BACKUP" > "$RESULTS/load/backup_manifest.txt" <<'EOF'
import os, sys
d = sys.argv[1]
for name in sorted(os.listdir(d)):
    p = os.path.join(d, name)
    if os.path.isfile(p):
        print(os.path.getsize(p), name)
EOF
cp "$RESULTS/load/db_summary.json" "$DB_BACKUP.ok"   # marker: verified backup
echo "backup ready: $(du -sh "$DB_BACKUP" | cut -f1)"

echo "random 4 KB read latency of the disk (direct I/O):"
python3 "$PROJ/analysis/disk_latency.py" "$DB_BACKUP" 2000 | tee "$RESULTS/load/disk_latency.txt" || true
