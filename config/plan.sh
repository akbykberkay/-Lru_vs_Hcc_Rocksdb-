# shellcheck shell=bash
# Experiment matrices (sourced by 04_calibrate_reads.sh and 05_run_experiments.sh).
# Each plan_E* function prints one line per configuration:
#   cache_type cache_mb shard_bits ratio threads exp_range variant reads
# variant (benchmarks of the W run / of the WM run, see scripts/run_one.sh):
#   std      readrandom                 / readrandom, readrandom
#   nocif    like std, with cache_index_and_filter_blocks=false
#   full     readtocache                / readtocache, readrandom   (whole DB cached first)
#   base     like std, with fixed reads (E5 baseline)
#   scan     readrandom, readseq        / readrandom, readseq, readrandom
#   scanall  readrandom, readtocache    / readrandom, readtocache, readrandom
# reads: "-" = calibrated per point (04_calibrate_reads.sh), or a fixed number.
#
# Setup document:
#   E0  64 MB cache; lru / auto HCC / fixed HCC; cache_high_pri_pool_ratio 0, 0.5, 1
#       (1 thread, uniform and skewed)
#   E1  cache size 32 MB, 128 MB, 512 MB, 2 GB; threads = 1; uniform and skewed
#   E2  threads 1, 2, 4, 8, ... up to #cores; cache 2 GB; uniform and skewed
#   E3  cache 1 GB, max threads; LRU with 1, 4, 16, 64 shards vs HCC with 1 and 4
#       shards (uniform and skewed)
#   E4  cache 64 MB; read_random_exp_range 0, 5, 10, 20; threads 1 and max
# Extensions:
#   E2F E2 with the whole DB in the cache (FULL_CACHE_MB): the setup document's
#       "fully cached" case, where only CPU and locking differ between caches
#   E3F E3 with the whole DB in the cache
#   E5  scan resistance (lecture 4): SCAN_CACHE_MB cache, 1 thread, skewed lookups;
#       no scan / a scan of SCAN_READS keys (~1x the cache) / a scan of the whole DB
# The instructor's suggestions after the midway report (scripts/run_suggestions.sh):
#   E0N E4N  E0 and E4 with cache_index_and_filter_blocks=false (variant nocif):
#            index and filter blocks live in the table readers, outside the block
#            cache. Same --reads as E0/E4, so the same key sequence.
#   E1X      cache sizes between 64 and 128 MB at skew 10: 80 and 96 MB with 1 and
#            max threads, and 128 MB with max threads (64 MB: E4; 128 MB, 1 thread: E1)
#   E2M E3M  E2 and E3 on a database of SMALL_KEYS keys (1M, ~0.5 GB) with a
#            SMALL_CACHE_MB (1 GB) cache that holds all of it (variant full). These
#            two need NUM_KEYS=$SMALL_KEYS and their own DATA_ROOT and RESULTS
#            (run_suggestions.sh sets them).

cfg() { echo "$1 $2 $3 $4 $5 $6 ${7:-std} ${8:--}"; }

plan_E0() {
  for x in 0 "$SKEW"; do
    for ratio in 0 0.5 1; do
      for ct in $CACHE_TYPES; do
        cfg "$ct" 64 "$(default_shard_bits "$ct" $((64 * MB)))" "$ratio" 1 "$x"
      done
    done
  done
}
plan_E1() {
  for x in 0 "$SKEW"; do
    for mb in 32 128 512 2048; do
      for ct in $CACHE_TYPES; do
        cfg "$ct" "$mb" "$(default_shard_bits "$ct" $((mb * MB)))" "$LRU_RATIO_DEFAULT" 1 "$x"
      done
    done
  done
}
plan_E2() {
  for x in 0 "$SKEW"; do
    for t in $(thread_series); do
      for ct in $CACHE_TYPES; do
        cfg "$ct" 2048 "$(default_shard_bits "$ct" $((2048 * MB)))" "$LRU_RATIO_DEFAULT" "$t" "$x"
      done
    done
  done
}
plan_E3() {
  for x in 0 "$SKEW"; do
    for bits in 0 2 4 6; do            # 1, 4, 16, 64 shards
      cfg lru_cache 1024 "$bits" "$LRU_RATIO_DEFAULT" "$MAX_THREADS" "$x"
    done
    for bits in 0 2; do                # 1, 4 shards
      for ct in $CACHE_TYPES; do
        [ "$ct" = lru_cache ] && continue
        cfg "$ct" 1024 "$bits" "$LRU_RATIO_DEFAULT" "$MAX_THREADS" "$x"
      done
    done
  done
}
plan_E4() {
  for t in 1 "$MAX_THREADS"; do
    for x in 0 5 10 20; do
      for ct in $CACHE_TYPES; do
        cfg "$ct" 64 "$(default_shard_bits "$ct" $((64 * MB)))" "$LRU_RATIO_DEFAULT" "$t" "$x"
      done
    done
  done
}
plan_E2F() {
  local mb="$FULL_CACHE_MB"
  for x in 0 "$SKEW"; do
    for t in $(thread_series); do
      for ct in $CACHE_TYPES; do
        cfg "$ct" "$mb" "$(default_shard_bits "$ct" $((mb * MB)))" "$LRU_RATIO_DEFAULT" "$t" "$x" full
      done
    done
  done
}
plan_E3F() {
  local mb="$FULL_CACHE_MB"
  for x in 0 "$SKEW"; do
    for bits in 0 2 4 6; do
      cfg lru_cache "$mb" "$bits" "$LRU_RATIO_DEFAULT" "$MAX_THREADS" "$x" full
    done
    for bits in 0 2; do
      for ct in $CACHE_TYPES; do
        [ "$ct" = lru_cache ] && continue
        cfg "$ct" "$mb" "$bits" "$LRU_RATIO_DEFAULT" "$MAX_THREADS" "$x" full
      done
    done
  done
}
plan_E5() {
  local mb="$SCAN_CACHE_MB"
  for v in base scan scanall; do
    for ct in $CACHE_TYPES; do
      cfg "$ct" "$mb" "$(default_shard_bits "$ct" $((mb * MB)))" "$LRU_RATIO_DEFAULT" 1 "$SKEW" "$v" "$SCAN_READS"
    done
  done
}

plan_E0N() {
  plan_E0 | awk '{$7 = "nocif"; print}'
}
plan_E4N() {
  plan_E4 | awk '{$7 = "nocif"; print}'
}
plan_E1X() {
  local mb t
  for mb in 80 96; do
    for t in 1 "$MAX_THREADS"; do
      for ct in $CACHE_TYPES; do
        cfg "$ct" "$mb" "$(default_shard_bits "$ct" $((mb * MB)))" "$LRU_RATIO_DEFAULT" "$t" "$SKEW"
      done
    done
  done
  for ct in $CACHE_TYPES; do
    cfg "$ct" 128 "$(default_shard_bits "$ct" $((128 * MB)))" "$LRU_RATIO_DEFAULT" "$MAX_THREADS" "$SKEW"
  done
}
plan_E2M() {
  local mb="$SMALL_CACHE_MB"
  for x in 0 "$SKEW"; do
    for t in $(thread_series); do
      for ct in $CACHE_TYPES; do
        cfg "$ct" "$mb" "$(default_shard_bits "$ct" $((mb * MB)))" "$LRU_RATIO_DEFAULT" "$t" "$x" full
      done
    done
  done
}
plan_E3M() {
  local mb="$SMALL_CACHE_MB"
  for x in 0 "$SKEW"; do
    for bits in 0 2 4 6; do
      cfg lru_cache "$mb" "$bits" "$LRU_RATIO_DEFAULT" "$MAX_THREADS" "$x" full
    done
    for bits in 0 2; do
      for ct in $CACHE_TYPES; do
        [ "$ct" = lru_cache ] && continue
        cfg "$ct" "$mb" "$bits" "$LRU_RATIO_DEFAULT" "$MAX_THREADS" "$x" full
      done
    done
  done
}

ALL_EXPERIMENTS="E0 E1 E2 E3 E4 E2F E3F E5"
# run_suggestions.sh: on the main DB, and on the small DB
SUGGESTED_EXPERIMENTS="E0N E4N E1X"
SMALL_DB_EXPERIMENTS="E2M E3M"

# Unique configuration lines of the given experiments, in plan order.
plan_lines() {
  local e
  for e in "$@"; do "plan_$e"; done | awk '!seen[$0]++'
}
