#!/usr/bin/env bash
# One repetition of one configuration.
#
#   1. Restore the DB from the backup (every run starts from the same copy).
#   2. W run : the warm-up only                       (e.g. readrandom,stats)
#   3. Restore the DB again.
#   4. WM run: the same warm-up, then the measurement (e.g. readrandom,stats,readrandom,stats)
#
# Throughput and latency (p50/p99/p99.9) are taken from the last readrandom of
# the WM run. The statistics tickers that db_bench prints are cumulative for the
# whole process and "resetstats" does not clear them, so the measured-phase
# counts are  WM - W  (setup doc: "subtract the warm-up counts"). With
# seed=42 the warm-up of both runs reads exactly the same keys.
#
# Variants (config/plan.sh):
#   std, base  W: readrandom                WM: readrandom, readrandom
#   nocif      as std, with cache_index_and_filter_blocks=false (index and filter
#              blocks stay in the table readers, outside the block cache)
#   full       W: readtocache               WM: readtocache, readrandom
#              (readtocache = one thread reads the whole DB in key order, which
#               loads every block into the cache, whatever --threads/--reads are)
#   scan       W: readrandom, readseq       WM: readrandom, readseq, readrandom
#              (readseq: each thread scans the first --reads keys in key order)
#   scanall    W: readrandom, readtocache   WM: readrandom, readtocache, readrandom
#
# usage: run_one.sh --cache_type=T --cache_mb=N --shard_bits=B --ratio=R \
#                   --threads=N --exp_range=X --reads=N --rep=K [--variant=V]
# env:   FORCE=1 re-runs a finished repetition;
#        LOCKSTAT=1 loads the mutex wait-time library (tools/lockstat) into
#        db_bench (LD_PRELOAD / DYLD_INSERT_LIBRARIES);
#        Linux: PERF=1 wraps db_bench in `perf stat` (cycles, instructions);
#        macOS: db_bench always runs under /usr/bin/time -l, which reports its
#        CPU cycles and instructions (TIME_L=0 turns this off).
set -euo pipefail
source "$(dirname "$0")/../config/common.sh"

CACHE_TYPE="" CACHE_MB="" SHARD_BITS="" RATIO="" THREADS="" EXP_RANGE="" READS="" REP="" VARIANT="std"
for arg in "$@"; do
  case "$arg" in
    --cache_type=*) CACHE_TYPE="${arg#*=}" ;;
    --cache_mb=*)   CACHE_MB="${arg#*=}" ;;
    --shard_bits=*) SHARD_BITS="${arg#*=}" ;;
    --ratio=*)      RATIO="${arg#*=}" ;;
    --threads=*)    THREADS="${arg#*=}" ;;
    --exp_range=*)  EXP_RANGE="${arg#*=}" ;;
    --reads=*)      READS="${arg#*=}" ;;
    --rep=*)        REP="${arg#*=}" ;;
    --variant=*)    VARIANT="${arg#*=}" ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done
for v in CACHE_TYPE CACHE_MB SHARD_BITS RATIO THREADS EXP_RANGE READS REP; do
  [ -n "${!v}" ] || { echo "missing --$(echo "$v" | tr 'A-Z' 'a-z')" >&2; exit 2; }
done
case "$CACHE_TYPE" in
  lru_cache|auto_hyper_clock_cache|fixed_hyper_clock_cache) ;;
  *) echo "cache_type must be set explicitly to lru_cache, auto_hyper_clock_cache or fixed_hyper_clock_cache" >&2; exit 2 ;;
esac
case "$VARIANT" in
  std|base|nocif) W_BENCH="readrandom,stats";               WM_BENCH="readrandom,stats,readrandom,stats" ;;
  full)     W_BENCH="readtocache,stats";                    WM_BENCH="readtocache,stats,readrandom,stats" ;;
  scan)     W_BENCH="readrandom,stats,readseq,stats";       WM_BENCH="readrandom,stats,readseq,stats,readrandom,stats" ;;
  scanall)  W_BENCH="readrandom,stats,readtocache,stats";   WM_BENCH="readrandom,stats,readtocache,stats,readrandom,stats" ;;
  *) echo "unknown --variant=$VARIANT (std, base, nocif, full, scan, scanall)" >&2; exit 2 ;;
esac
if [ "$THREADS" -gt "$MAX_THREADS" ]; then
  echo "threads=$THREADS is more than the $MAX_THREADS CPU cores (setup doc forbids this)" >&2; exit 2
fi
[ -f "$DB_BACKUP.ok" ] || { echo "no verified backup at $DB_BACKUP (run 02_load_db.sh first)" >&2; exit 1; }
if [ "${LOCKSTAT:-0}" = "1" ] && [ ! -f "$LOCKSTAT_LIB" ]; then
  echo "LOCKSTAT=1 but $LOCKSTAT_LIB is missing (run 01_build_rocksdb.sh)" >&2; exit 1
fi

CFG="${CACHE_TYPE}__c${CACHE_MB}M__s${SHARD_BITS}__r${RATIO}__t${THREADS}__x${EXP_RANGE}__n${READS}"
[ "$VARIANT" != std ] && CFG="${CFG}__v${VARIANT}"
OUT="$RESULTS/raw/$CFG/rep$REP"
if [ -f "$OUT/done" ] && [ "${FORCE:-0}" != "1" ]; then
  echo "skip (done): $CFG rep$REP"
  exit 0
fi
rm -rf "$OUT"
mkdir -p "$OUT"

# The setup document's flags, with cache_index_and_filter_blocks=false for nocif.
RUN_COMMON=("${COMMON_FLAGS[@]}")
CIF=true
if [ "$VARIANT" = nocif ]; then
  CIF=false
  for i in "${!RUN_COMMON[@]}"; do
    [ "${RUN_COMMON[$i]}" = "--cache_index_and_filter_blocks=true" ] && RUN_COMMON[$i]="--cache_index_and_filter_blocks=false"
  done
fi

CACHE_FLAGS=(
  --cache_type="$CACHE_TYPE"
  --cache_size=$((CACHE_MB * MB))
  --cache_numshardbits="$SHARD_BITS"
  --cache_high_pri_pool_ratio="$RATIO"
)
READ_FLAGS=(
  --threads="$THREADS"
  --reads="$READS"
  --read_random_exp_range="$EXP_RANGE"
)

restore_db() {
  copy_db "$DB_BACKUP" "$DB_DIR"
  sync
  # Not needed with direct I/O, but harmless when allowed (Linux only; on macOS
  # the APFS clone's files have no cached pages to begin with).
  if [ -w /proc/sys/vm/drop_caches ]; then echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true; fi
}

WRAP=()   # outermost wrapper: perf stat (Linux, PERF=1) or /usr/bin/time -l (macOS)
if [ "$OS" = Darwin ]; then
  [ "${TIME_L:-1}" = "1" ] && WRAP=(/usr/bin/time -l)
elif [ "${PERF:-0}" = "1" ] && command -v perf >/dev/null 2>&1; then
  WRAP=(perf stat -x, -e task-clock,cycles,instructions,context-switches,cpu-migrations)
fi

run_phase() {  # $1 = tag (w | wm), $2 = benchmark list
  local tag="$1" benchmarks="$2"
  restore_db
  local cmd=("$DB_BENCH" --db="$DB_DIR" "${RUN_COMMON[@]}" "${RUN_FLAGS[@]}"
             "${CACHE_FLAGS[@]}" "${READ_FLAGS[@]}" --benchmarks="$benchmarks")
  local full=("${cmd[@]}")
  if [ "${LOCKSTAT:-0}" = "1" ]; then
    # env sets the variable itself, so it also survives the protected
    # /usr/bin/time on macOS (which drops inherited DYLD_* variables).
    if [ "$OS" = Darwin ]; then
      full=(env DYLD_INSERT_LIBRARIES="$LOCKSTAT_LIB" LOCKSTAT_OUT="$OUT/$tag.lockstat.json" "${full[@]}")
    else
      full=(env LD_PRELOAD="$LOCKSTAT_LIB" LOCKSTAT_OUT="$OUT/$tag.lockstat.json" "${full[@]}")
    fi
  fi
  if [ "${#WRAP[@]}" -gt 0 ]; then
    if [ "${WRAP[0]}" = perf ]; then
      full=("${WRAP[@]}" -o "$OUT/$tag.perf.csv" -- "${full[@]}")
    else
      full=("${WRAP[@]}" "${full[@]}")
    fi
  fi
  printf '%q ' "${cmd[@]}" > "$OUT/$tag.cmd"
  echo >> "$OUT/$tag.cmd"
  python3 "$PROJ/analysis/rusage_run.py" "$OUT/$tag.rusage.json" "$OUT/$tag.log" "${full[@]}" || {
    echo "db_bench failed ($tag), see $OUT/$tag.log" >&2; tail -20 "$OUT/$tag.log" "$OUT/$tag.log.err" >&2; exit 1; }
  # Full options string of this run (slides: print it into every results file).
  cp "$(latest_options "$DB_DIR")" "$OUT/$tag.OPTIONS"
  gzip -c "$DB_DIR/LOG" > "$OUT/$tag.LOG.gz"
}

start=$(now_iso)
run_phase w  "$W_BENCH"
run_phase wm "$WM_BENCH"

cat > "$OUT/meta.json" <<EOF
{
  "config_id": "$CFG",
  "rep": $REP,
  "cache_type": "$CACHE_TYPE",
  "cache_mb": $CACHE_MB,
  "shard_bits": $SHARD_BITS,
  "high_pri_pool_ratio": $RATIO,
  "threads": $THREADS,
  "read_random_exp_range": $EXP_RANGE,
  "reads_per_thread": $READS,
  "variant": "$VARIANT",
  "num_keys": $NUM_KEYS,
  "cache_index_and_filter_blocks": $CIF,
  "benchmarks_w": "$W_BENCH",
  "benchmarks_wm": "$WM_BENCH",
  "max_threads": $MAX_THREADS,
  "lockstat": ${LOCKSTAT:-0},
  "os": "$OS",
  "host": "$(hostname)",
  "rocksdb_tag": "$ROCKSDB_TAG",
  "db_bench_sha256": "$(sha256_of "$DB_BENCH")",
  "started": "$start",
  "finished": "$(now_iso)"
}
EOF
touch "$OUT/done"
echo "done: $CFG rep$REP"
