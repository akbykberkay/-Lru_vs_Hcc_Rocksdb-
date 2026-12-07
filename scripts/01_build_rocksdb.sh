#!/usr/bin/env bash
# Build db_bench, sst_dump and ldb from RocksDB v11.8.1 in release mode, and the
# mutex wait-time library (tools/lockstat).
#
#  * DEBUG_LEVEL=0  -> -O2 -DNDEBUG (the Makefile default is DEBUG_LEVEL=1,
#                      which keeps assertions on and makes benchmarks slow).
#  * DISABLE_JEMALLOC=1 -> the system malloc on every machine, so results do not
#                      depend on whether jemalloc happens to be installed.
#  * PORTABLE unset  -> -march=native on x86 (RocksDB adds no -march on arm64):
#                      build on the machine that runs the experiments.
#
# Linux needs: git, g++ (C++20), make, libgflags-dev, and the compression
#   headers RocksDB normally builds with (libsnappy-dev liblz4-dev libzstd-dev
#   zlib1g-dev libbz2-dev).
# macOS needs: the Xcode command line tools (xcode-select --install) and
#   Homebrew: brew install bash gflags snappy lz4 zstd   (and optionally make).
# The experiments use compression_type=none, but RocksDB 11.8.1 does not compile
# in release mode without Snappy (unused parameter in util/compression.cc +
# -Werror); if Snappy is missing, or the compiler raises a new warning, we build
# with DISABLE_WARNING_AS_ERROR=1, which only affects compiler warnings.
# Usage: scripts/01_build_rocksdb.sh            (JOBS=<n> to override)
set -euo pipefail
source "$(dirname "$0")/../config/common.sh"

JOBS="${JOBS:-$(logical_cpus)}"
mkdir -p "$RESULTS"

if [ "$OS" = Darwin ]; then
  CXX_CHECK="${CXX:-c++}"
  if command -v brew >/dev/null 2>&1; then
    BREW_PREFIX="$(brew --prefix)"
    # Apple clang does not search the Homebrew prefix by default.
    export CPATH="$BREW_PREFIX/include${CPATH:+:$CPATH}"
    export LIBRARY_PATH="$BREW_PREFIX/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
  else
    echo "ERROR: Homebrew not found (https://brew.sh), needed for gflags and snappy" >&2
    exit 1
  fi
  MAKE_CMD="$(command -v gmake || command -v make)"
  GFLAGS_HINT="brew install gflags"
  SNAPPY_HINT="brew install snappy"
else
  CXX_CHECK="${CXX:-g++}"
  MAKE_CMD="make"
  GFLAGS_HINT="sudo apt-get install libgflags-dev"
  SNAPPY_HINT="sudo apt-get install libsnappy-dev"
fi

if [ ! -d "$ROCKSDB_SRC" ]; then
  git clone --depth 1 --branch "$ROCKSDB_TAG" https://github.com/facebook/rocksdb.git "$ROCKSDB_SRC"
fi

cd "$ROCKSDB_SRC"
ver=$(awk '/define ROCKSDB_(MAJOR|MINOR|PATCH)/{printf "%s%s", sep, $3; sep="."}' include/rocksdb/version.h)
echo "RocksDB source version: $ver  commit: $(git rev-parse HEAD 2>/dev/null || echo unknown)"
if [ "v$ver" != "$ROCKSDB_TAG" ]; then
  echo "ERROR: source is $ver but ROCKSDB_TAG is $ROCKSDB_TAG" >&2
  exit 1
fi

if ! echo '#include <gflags/gflags.h>' | "$CXX_CHECK" -x c++ -fsyntax-only - 2>/dev/null; then
  echo "ERROR: gflags headers not found ($GFLAGS_HINT)" >&2
  exit 1
fi

MAKE_VARS=(DEBUG_LEVEL=0 DISABLE_JEMALLOC=1)
if ! echo '#include <snappy.h>' | "$CXX_CHECK" -x c++ -fsyntax-only - 2>/dev/null; then
  echo "NOTE: snappy headers not found ($SNAPPY_HINT); building with DISABLE_WARNING_AS_ERROR=1"
  MAKE_VARS+=(DISABLE_WARNING_AS_ERROR=1)
fi

{
  echo "# build started $(now_iso) on $(hostname)"
  echo "# compiler: $("$CXX_CHECK" --version | head -1)"
  echo "# make: $("$MAKE_CMD" --version | head -1)"
  echo "# AUTO_CLEAN=1 $MAKE_CMD -j$JOBS ${MAKE_VARS[*]} db_bench sst_dump ldb"
} > "$RESULTS/build.log"

if ! AUTO_CLEAN=1 "$MAKE_CMD" -j"$JOBS" "${MAKE_VARS[@]}" db_bench sst_dump ldb 2>&1 | tee -a "$RESULTS/build.log"; then
  case " ${MAKE_VARS[*]} " in
    *" DISABLE_WARNING_AS_ERROR=1 "*) echo "ERROR: build failed, see $RESULTS/build.log" >&2; exit 1 ;;
  esac
  echo "NOTE: build failed; retrying with DISABLE_WARNING_AS_ERROR=1" | tee -a "$RESULTS/build.log"
  MAKE_VARS+=(DISABLE_WARNING_AS_ERROR=1)
  AUTO_CLEAN=1 "$MAKE_CMD" -j"$JOBS" "${MAKE_VARS[@]}" db_bench sst_dump ldb 2>&1 | tee -a "$RESULTS/build.log"
fi

# Mutex wait-time library (optional LOCKSTAT=1 runs).
if [ "$OS" = Darwin ]; then
  cc -O2 -Wall -dynamiclib -o "$LOCKSTAT_LIB" "$PROJ/tools/lockstat/lockstat_macos.c"
else
  gcc -O2 -Wall -shared -fPIC -ftls-model=initial-exec -o "$LOCKSTAT_LIB" \
      "$PROJ/tools/lockstat/lockstat.c" -ldl -lpthread
fi

# Record exactly how the binary was built.
{
  echo "rocksdb_version=$ver"
  echo "rocksdb_commit=$(git rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "build_date=$(now_iso)"
  echo "host=$(hostname)"
  echo "os=$OS $(uname -r) $(uname -m)"
  echo "compiler=$("$CXX_CHECK" --version | head -1)"
  echo "make_vars=${MAKE_VARS[*]}"
  echo "opt_flags=-O2 -fno-omit-frame-pointer -momit-leaf-frame-pointer -DNDEBUG (Makefile, DEBUG_LEVEL=0)"
  echo "platform_cxxflags=$(grep '^PLATFORM_CXXFLAGS=' make_config.mk | cut -d= -f2- | tr -s ' ' | cut -c1-400)"
  echo "db_bench_sha256=$(sha256_of db_bench)"
} > "$RESULTS/build_info.txt"

# Sanity: the release binary must not print the assertion/optimization warnings.
tmpdb=$(mktemp -d)
out=$(./db_bench --db="$tmpdb" --benchmarks=crc32c --num=1000 2>&1 || true)
rm -rf "$tmpdb"
if echo "$out" | grep -qE "WARNING: (Assertions|Optimization)"; then
  echo "ERROR: db_bench was built without optimizations or with assertions" >&2
  exit 1
fi
echo "OK: $(echo "$out" | grep -m1 'RocksDB:')"
cat "$RESULTS/build_info.txt"
