# shellcheck shell=bash
# -----------------------------------------------------------------------------
# Common configuration for "Performance comparison of RocksDB's HyperClockCache
# and LRUCache" (CS 434/634 project P1).
#
# Every flag below comes from the instructor's setup document
# (project_LRUvsHCC_setup.pdf). Each db_bench invocation (load and every
# measurement run) passes ALL of these flags, because table options such as
# bloom_bits and cache_index_and_filter_blocks are not stored in the DB and
# must be given again on every open.
#
# Runs on Linux and on macOS (Apple Silicon). This file is sourced by the
# scripts in ../scripts. Paths can be overridden from the environment, e.g.
#   DATA_ROOT=/mnt/nvme/lruhcc ./scripts/02_load_db.sh
# -----------------------------------------------------------------------------

# mapfile, ${arr[@]} under set -u, ...: bash 4 or newer (macOS ships bash 3.2;
# `brew install bash` and open a new terminal).
if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "ERROR: these scripts need bash 4 or newer (macOS: brew install bash, then open a new terminal)" >&2
  return 1 2>/dev/null || exit 1
fi

OS="$(uname -s)"   # Linux or Darwin
PROJ="${PROJ:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# RocksDB version under test (latest tagged release when the project started).
ROCKSDB_TAG="${ROCKSDB_TAG:-v11.8.1}"
ROCKSDB_SRC="${ROCKSDB_SRC:-$PROJ/rocksdb}"
DB_BENCH="${DB_BENCH:-$ROCKSDB_SRC/db_bench}"
SST_DUMP="${SST_DUMP:-$ROCKSDB_SRC/sst_dump}"
LDB="${LDB:-$ROCKSDB_SRC/ldb}"

# Data directories, about 11 GB: the DB (~5.2 GB) + a backup.
#  Linux: ext4 or xfs (direct I/O = O_DIRECT; tmpfs does not support it).
#  macOS: APFS. RocksDB implements use_direct_reads with fcntl(F_NOCACHE), and
#         the ".noindex" suffix keeps Spotlight from indexing the 5 GB of SST files.
if [ "$OS" = Darwin ]; then
  DATA_ROOT="${DATA_ROOT:-$PROJ/data.noindex}"
  RESULTS="${RESULTS:-$PROJ/results_mac}"
else
  DATA_ROOT="${DATA_ROOT:-$PROJ/data}"
  RESULTS="${RESULTS:-$PROJ/results}"
fi
DB_DIR="${DB_DIR:-$DATA_ROOT/db}"            # working copy used by every run
DB_BACKUP="${DB_BACKUP:-$DATA_ROOT/db_backup}"  # pristine copy made after the load

# ---------------------------------------------------------------- LSM (setup doc)
LSM_FLAGS=(
  --write_buffer_size=4194304                  # Write buffer = 4 MB
  --target_file_size_base=1048576              # SST file size = 1 MB
  --level0_file_num_compaction_trigger=4       # files in L0 = 4
  --max_bytes_for_level_multiplier=2           # size ratio = 2
  --max_bytes_for_level_base=33554432          # L1 = 4 MB * 4 * 2 = 32 MB
  --level_compaction_dynamic_level_bytes=false
  --num_levels=9
  --disable_wal=true
  --cache_index_and_filter_blocks=true
  --block_size=4096                            # 4 KB blocks
  --bloom_bits=10                              # Bloom filter bits per key
  --compression_type=none
  --use_direct_reads=true                      # direct I/O for reads
  --use_direct_io_for_flush_and_compaction=true
)

# ----------------------------------------------------------- Workload (setup doc)
NUM_KEYS="${NUM_KEYS:-10000000}"               # 10M keys -> ~5 GB tree
WORKLOAD_FLAGS=(
  --num="$NUM_KEYS"
  --key_size=64
  --value_size=440
)

# -------------------------------------------------------------- Other (setup doc)
OTHER_FLAGS=(
  --seed=42                                    # same keys for every cache
  --statistics=1
  --histogram=1
)

COMMON_FLAGS=("${LSM_FLAGS[@]}" "${WORKLOAD_FLAGS[@]}" "${OTHER_FLAGS[@]}")

# Flags for every measurement run on the backed-up DB (setup doc: "reuse the
# same copy for every run (use_existing_db=true, disable_auto_compactions=true)").
RUN_FLAGS=(
  --use_existing_db=true
  --disable_auto_compactions=true
)

# ------------------------------------------------------------- Machine helpers
logical_cpus() {
  if [ "$OS" = Darwin ]; then sysctl -n hw.logicalcpu; else nproc; fi
}
# "Threads never more than the number of CPU cores": physical cores by default.
# Apple Silicon has no SMT, so this is all performance + efficiency cores.
physical_cores() {
  local n=""
  if [ "$OS" = Darwin ]; then
    n=$(sysctl -n hw.physicalcpu 2>/dev/null)
  else
    n=$(lscpu -p=Core,Socket 2>/dev/null | grep -v '^#' | sort -u | wc -l)
  fi
  if [ -z "$n" ] || [ "$n" -eq 0 ]; then n=$(logical_cpus); fi
  echo "$n"
}
MAX_THREADS="${MAX_THREADS:-$(physical_cores)}"

now_iso() { date +%Y-%m-%dT%H:%M:%S%z; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# Newest OPTIONS file of a DB (names are OPTIONS-<6-digit number>).
latest_options() { ls "$1"/OPTIONS-* 2>/dev/null | sort | tail -1; }

# Copy a DB directory: $1 -> $2 (replacing $2).
#  macOS: an APFS clone (cp -c): instant, takes no space, and the clone's files
#         have no pages in the OS cache, so every run starts cold.
#  Linux: rsync.
copy_db() {
  if [ "$OS" = Darwin ]; then
    rm -rf "$2"
    cp -cR "$1" "$2" 2>/dev/null || { rm -rf "$2"; cp -R "$1" "$2"; }
  else
    mkdir -p "$2"
    rsync -a --delete "$1/" "$2/"
  fi
}

# ~5,200 SST files stay open (max_open_files=-1); macOS allows only 256 by default.
raise_open_files() {
  local cur want=65536 maxp
  cur=$(ulimit -n)
  [ "$cur" = unlimited ] && return 0
  [ "$cur" -ge 10000 ] && return 0
  if [ "$OS" = Darwin ]; then
    maxp=$(sysctl -n kern.maxfilesperproc 2>/dev/null || echo 10240)
    [ "$maxp" -lt "$want" ] && want=$maxp
  fi
  ulimit -n "$want" 2>/dev/null || ulimit -n 10240 2>/dev/null || {
    echo "ERROR: could not raise the open-file limit (ulimit -n 65536)" >&2; return 1; }
}
raise_open_files || true

# Mutex wait-time library for LOCKSTAT=1 runs (built by 01_build_rocksdb.sh).
if [ "$OS" = Darwin ]; then
  LOCKSTAT_LIB="$PROJ/tools/lockstat/liblockstat.dylib"
else
  LOCKSTAT_LIB="$PROJ/tools/lockstat/liblockstat.so"
fi

# Thread counts for E2: 1, 2, 4, 8, ... and finally MAX_THREADS itself.
thread_series() {
  local t=1 out=()
  while [ "$t" -lt "$MAX_THREADS" ]; do out+=("$t"); t=$((t * 2)); done
  out+=("$MAX_THREADS")
  echo "${out[@]}"
}

# Repetitions per configuration (setup doc: "Repeat each run 3 times").
REPS="${REPS:-3}"

# The three cache implementations compared in every experiment.
CACHE_TYPES="${CACHE_TYPES:-lru_cache auto_hyper_clock_cache fixed_hyper_clock_cache}"

# LRU high-priority pool ratio used everywhere except the ratio sweep
# (setup doc: "LRU: cache_type=lru_cache, cache_high_pri_pool_ratio=0.5").
LRU_RATIO_DEFAULT=0.5

# Default number of shard bits, set explicitly on every run (setup doc: "Always
# set cache_numshardbits explicitly"). These reproduce RocksDB 11.8's own
# defaults (cache/sharded_cache.cc, GetDefaultCacheShardBits):
#   LRUCache:        one shard per 512 KB, at most 64 shards -> 6 bits for >= 32 MB
#   HyperClockCache: one shard per 32 MB,  at most 64 shards
default_shard_bits() {  # $1 = cache_type, $2 = capacity in bytes
  local type="$1" cap="$2" min_shard bits=0
  if [ "$type" = "lru_cache" ]; then min_shard=$((512 * 1024)); else min_shard=$((32 * 1024 * 1024)); fi
  local n=$((cap / min_shard))
  while [ "$bits" -lt 6 ] && [ "$n" -ge 2 ]; do n=$((n >> 1)); bits=$((bits + 1)); done
  echo "$bits"
}

MB=$((1024 * 1024))
GB=$((1024 * MB))

# "Skewed" in E0-E3 (the setup doc lists 5, 10, 20 as increasing skew; E4 sweeps all).
SKEW="${SKEW:-10}"

# Extensions beyond the setup document (see config/plan.sh):
#  E2F/E3F  "fully cached": the whole DB (4.8 GiB of data blocks, ~5.4 GB as cache
#           charge) is loaded into a cache of FULL_CACHE_MB by one sequential pass
#           (db_bench readtocache) before the measured lookups. Needs RAM well above
#           FULL_CACHE_MB (16 GB is enough for 6 GB).
#  E5       scan resistance: hot-set lookups, then a sequential scan, then lookups.
FULL_CACHE_MB="${FULL_CACHE_MB:-6144}"
SCAN_CACHE_MB="${SCAN_CACHE_MB:-512}"
SCAN_READS="${SCAN_READS:-1000000}"   # lookups per phase = keys in the readseq scan
#  E2M/E3M  the instructor's suggestion: a 1M-key database (~0.5 GB) and a 1 GB
#           cache that holds all of it (scripts/run_suggestions.sh)
SMALL_KEYS="${SMALL_KEYS:-1000000}"
SMALL_CACHE_MB="${SMALL_CACHE_MB:-1024}"

# Lookups per thread (db_bench --reads; the warm-up and the measured phase each
# do this many). Chosen per experimental point (cache size, threads, skew,
# variant) by scripts/04_calibrate_reads.sh, which writes $READS_FILE:
#   reads = max(lookups a uniform warm-up needs to fill the cache,
#               fastest throughput at that point x TARGET_SECONDS)
# ("full" points need no fill term: their warm-up is the sequential pass.)
# All cache types at a point get the same value, so they see the same keys.
READS_FILE="${READS_FILE:-$RESULTS/reads.tsv}"
reads_for_point() {  # $1 = cache MB, $2 = threads, $3 = read_random_exp_range, $4 = variant
  if [ -n "${READS_FIXED:-}" ]; then echo "$READS_FIXED"; return; fi
  [ -f "$READS_FILE" ] || { echo "missing $READS_FILE: run scripts/04_calibrate_reads.sh" >&2; return 1; }
  local r v="${4:-std}"
  case "$v" in base|nocif) v=std ;; esac   # same lookups as the std point
  r=$(awk -F'\t' -v m="$1" -v t="$2" -v x="$3" -v v="$v" \
      'NR>1 && $1==m && $2==t && $3==x && ($8==v || ($8=="" && v=="std")) {print $4; exit}' "$READS_FILE")
  [ -n "$r" ] || { echo "no reads for cache=${1}MB threads=$2 exp_range=$3 variant=$v in $READS_FILE" >&2; return 1; }
  echo "$r"
}
