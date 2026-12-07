# HyperClockCache vs LRUCache in RocksDB

**CS 434/634, Fall 2026 · Project P1 · Mustafa Berkay Akbiyik**

A performance comparison of RocksDB's two block caches, **LRUCache** and
**HyperClockCache** (auto and fixed variants), run with `db_bench` from RocksDB
**v11.8.1** and configured exactly as in the instructor's setup document. This
repository holds the code that builds the database and runs every experiment,
and all raw logs and processed results of both full runs: the midway run on a
2-core cloud VM (246 measurements) and the final run on a 10-core MacBook Pro M4
(459 measurements, including three added experiments: E2F, E3F and E5), plus the
runs for the instructor's suggestions after the midway report (285 measurements:
E0N, E4N, E1X, E2M, E3M). 990 measurements in all.

## Start here

| If you want to… | Open |
|---|---|
| Read the final results (Mac M4, both machines compared) | [`docs/RESULTS_MAC.md`](docs/RESULTS_MAC.md) |
| Read the midway results (2-core VM) | [`docs/RESULTS.md`](docs/RESULTS.md) |
| See how each line of the setup document is implemented | [`docs/REQUIREMENTS_TRACE.md`](docs/REQUIREMENTS_TRACE.md) |
| See one table per experiment | [`results_mac/tables/`](results_mac/tables) (Mac), [`results/tables/`](results/tables) (VM) |
| See the figures | [`results_mac/figures/`](results_mac/figures), [`results/figures/`](results/figures); the slide versions are in each `figures/slides/` |
| Use the numbers yourself | `csv/summary.csv` (one row per configuration) and `csv/runs.csv` (one row per repetition) in [`results_mac/`](results_mac/csv) and [`results/`](results/csv) |
| See the runs for the instructor's suggestions | [`docs/RESULTS_MAC.md`](docs/RESULTS_MAC.md#the-instructors-suggestions), [`results_mac_1m/`](results_mac_1m) (the 1M-key DB) |
| Inspect a single run | unzip [`results_mac/raw_part1.zip`](results_mac/raw_part1.zip) and [`raw_part2.zip`](results_mac/raw_part2.zip), or [`results/raw.zip`](results/raw.zip), then open `raw/<config>/rep<k>/` (see [Output](#output) for the naming) |
| Rerun on a Mac (Apple Silicon) | [Running on macOS](#running-on-macos-apple-silicon) |
| Rerun everything | [How to reproduce](#how-to-reproduce) |

To keep the repository small, the raw logs are zipped: `results_mac/raw_part1.zip`
and `raw_part2.zip` (final run, 459 measurements, in two halves to stay under
GitHub's upload limit), `results_mac/raw_suggestions.zip` (E0N, E4N, E1X:
153), `results_mac_1m/raw.zip` (E2M, E3M: 132), `results/raw.zip` (midway run,
246), `results*/calibration.zip`, `results_mac*_lockstat/raw.zip`,
`results_lockstat/raw.zip` and `results_smoke/raw.zip`. Unzip each one in its own folder to get the
folder layout described below.

## Key findings

From the final run on the MacBook Pro M4 (10 cores), confirmed in direction by
the midway run on the 2-core VM; details in [`docs/RESULTS_MAC.md`](docs/RESULTS_MAC.md).

1. **Small caches (32–64 MB): LRUCache wins by 10–26 %.** Its high-priority
   pool keeps the 34.8 MiB of index and filter blocks cached. HyperClockCache
   has no pools and only starts these blocks with a higher CLOCK count, so it
   misses more of them, and every miss is an extra disk read (E0, E1, E4; on
   the VM 6–16 % at 64 MB). With `cache_index_and_filter_blocks=false` (E4N)
   the gap with uniform keys disappears (within 2 %), which confirms the cause;
   between 64 and 128 MB it shrinks steadily as index and filter fit (E1X).
2. **Disk-bound with index and filter cached: within a few percent.** With
   uniform keys the caches stay within ±3 % from 512 MB up, at 1–10 threads
   (E1, E2, E3). With skewed keys HyperClockCache is up to 11 % slower,
   because a block that is hit moves into LRU's high-priority pool; with the
   pool ratio at 0, LRU misses as many data blocks as HyperClockCache (E0N).
3. **Fully cached with many threads: HyperClockCache is 1.5–1.7× faster.** At
   10 threads LRU readers spend 16–18 % of their time waiting for a shard
   mutex (61 % with one shard) and an LRU lookup costs 25K CPU cycles instead
   of 16–17K (E2F, E3F). A 1M-key DB in a 1 GB cache gives the same result
   (E2M, E3M). HyperClockCache lookups take no mutex.
4. **Scans: LRUCache is scan-resistant, HyperClockCache loses 5–6 %.** After a
   scan of the whole database through a 512 MB cache LRU's miss ratios do not
   move; HyperClockCache misses 1.3 points more data blocks (E5).

### At a glance

Final run on the Mac. Blue = LRUCache, orange = HyperClockCache (auto), green =
HyperClockCache (fixed). Each value is the mean of 3 runs; whiskers show
min–max. "Skewed" = `read_random_exp_range=10`. The midway charts from the VM
are in [`results/figures/slides/`](results/figures/slides).

**E0** · 64 MB cache, 1 thread: LRU's priority pool keeps index and filter
blocks cached; the ratio does nothing for HyperClockCache.
![E0](results_mac/figures/slides/e0.png)

**E1** · cache size, 1 thread: LRU's lead fades as the cache grows.
![E1](results_mac/figures/slides/e1.png)

**E4** · skew, 64 MB cache: LRU leads at every skew level, with 1 and 10 threads.
![E4](results_mac/figures/slides/e4.png)

**E2** · threads, 2 GB cache: disk-bound, all three scale about 8× to 10 threads.
![E2](results_mac/figures/slides/e2.png)

**E2F** · threads, whole DB cached: LRU stops scaling after 4 threads.
![E2F](results_mac/figures/slides/e2f.png)

**CPU** · whole DB cached, uniform keys: cycles per lookup, and the share of LRU
reader time spent waiting for a shard mutex (separate lock-timing pass).
![CPU](results_mac/figures/slides/cpu.png)

**E3 and E3F** · shards at 10 threads: they matter only when lookups are
CPU-bound.
![E3 and E3F](results_mac/figures/slides/e3f.png)

**E5** · scans, 512 MB cache, 1 thread, skewed keys: a full scan costs
HyperClockCache 5–6 %, LRU nothing.
![E5](results_mac/figures/slides/e5.png)

**Latency** · p50 / p99 / p99.9 in three regimes: 64 MB (E4), fully cached at
10 threads (E2F), after a full scan (E5).
![Latency](results_mac/figures/slides/latency.png)

**Suggestion 3: E4N and E0N** · 64 MB with index and filter outside the cache
(bold; faint lines: E4). With uniform keys the gap is gone; with skewed keys
LRU keeps its lead only while it has a pool.
![E4N and E0N](results_mac/figures/slides/e4n.png)

**Suggestion 4: E1X** · 64–128 MB at skew 10: LRU's lead shrinks as index and
filter fit more easily.
![E1X](results_mac/figures/slides/e1x.png)

**Suggestion 1: E2M and E3M** · a 1M-key DB in a 1 GB cache repeats E2F/E3F.
![E2M and E3M](results_mac/figures/slides/e2m.png)

## Experiments and where their results are

| | Configuration | VM, 2 vCPUs (midway) | Mac M4, 10 cores (final) |
|---|---|---|---|
| E0 | 64 MB, `cache_high_pri_pool_ratio` 0 / 0.5 / 1, 1 thread | [table](results/tables/E0_ratio.md) · [figure](results/figures/E0_ratio.png) | [table](results_mac/tables/E0_ratio.md) · [figure](results_mac/figures/E0_ratio.png) |
| E1 | 32 MB, 128 MB, 512 MB, 2 GB; 1 thread; uniform and skewed | [table](results/tables/E1_cache_size.md) · [figure](results/figures/E1_cache_size.png) | [table](results_mac/tables/E1_cache_size.md) · [figure](results_mac/figures/E1_cache_size.png) |
| E2 | 2 GB; 1, 2, … up to #cores threads | [table](results/tables/E2_threads.md) · [figure](results/figures/E2_threads.png) | [table](results_mac/tables/E2_threads.md) · [figure](results_mac/figures/E2_threads.png) |
| E3 | 1 GB; LRU 1/4/16/64 shards vs HCC 1/4 shards; max threads | [table](results/tables/E3_shards.md) · [figure](results/figures/E3_shards.png) | [table](results_mac/tables/E3_shards.md) · [figure](results_mac/figures/E3_shards.png) |
| E4 | 64 MB; `read_random_exp_range` 0/5/10/20; 1 and max threads | [table](results/tables/E4_skew.md) · [figure](results/figures/E4_skew.png) | [table](results_mac/tables/E4_skew.md) · [figure](results_mac/figures/E4_skew.png) |
| E2F | E2 with the whole DB in a 6 GB cache; 1–10 threads | – | [table](results_mac/tables/E2F_threads_full.md) · [figure](results_mac/figures/E2F_threads_full.png) |
| E3F | E3 with the whole DB in a 6 GB cache; 10 threads | – | [table](results_mac/tables/E3F_shards_full.md) · [figure](results_mac/figures/E3F_shards_full.png) |
| E5 | scans: 512 MB, 1 thread, skewed; no scan, a 1M-key scan or a full scan before measuring | – | [table](results_mac/tables/E5_scans.md) |
| E0N, E4N | E0 and E4 with `cache_index_and_filter_blocks=false` (instructor's suggestion 3) | – | [E0N](results_mac/tables/E0N.md) · [E4N](results_mac/tables/E4N.md) |
| E1X | 80 and 96 MB (and 128 MB at 10 threads) at skew 10 (suggestion 4) | – | [table](results_mac/tables/E1X.md) |
| E2M, E3M | E2 and E3 on a 1M-key DB with a 1 GB cache that holds it (suggestion 1) | – | [E2M](results_mac_1m/tables/E2M_threads_1m.md) · [E3M](results_mac_1m/tables/E3M_shards_1m.md) · [lock wait](results_mac_1m/tables/lock_wait.md) |
| lock wait | separate pass with mutex timing (`LOCKSTAT=1`) | [lock_wait.md](results/tables/lock_wait.md) | [lock_wait.md](results_mac/tables/lock_wait.md) |

E0 is the setup document's 64 MB block that varies the pool ratio. VM: 82
configurations × 3 repetitions = 246 measurements; Mac: 153 × 3 = 459, plus
51 × 3 = 153 (E0N, E4N, E1X) and 44 × 3 = 132 (E2M, E3M). Each run
has a summary table: [`results/tables/summary.md`](results/tables/summary.md),
[`results_mac/tables/summary.md`](results_mac/tables/summary.md).

Metrics, as the setup document asks: throughput (ops/s); read latency p50, p99,
p99.9; block-cache miss ratio split into data, index and filter blocks. The
lecture also asks for CPU cost and lock wait time: the tables report CPU time
per lookup (and CPU cycles per lookup on the Mac), and the `lock_wait.md`
tables report LRU's mutex wait time.

## Repository map

```
config/
  common.sh              every db_bench flag from the setup document, paths, cache settings
  plan.sh                the configurations of E0–E4, E2F, E3F, E5
scripts/
  00_env_info.sh         record CPU, RAM, disk, kernel             -> results/env.txt
  01_build_rocksdb.sh    clone RocksDB v11.8.1, release build of db_bench, build tools/lockstat
  02_load_db.sh          load 10M keys, verify, back up the DB     -> data/db_backup, results/load/
  03_smoke_test.sh       one-minute check of the whole pipeline    -> results_smoke/
  04_calibrate_reads.sh  choose the number of lookups per point    -> results/reads.tsv, results/calibration/
  05_run_experiments.sh  run E0–E4 (and E2F, E3F, E5), 3 repetitions, resumable -> results/raw/
  run_all.sh             unattended: calibration, all experiments, lock-wait pass, parse, zip
  run_suggestions.sh     the instructor's suggestions after run_all.sh: E0N, E4N, E1X, then a
                         1M-key DB with E2M, E3M and their lock-wait pass; parse, zip
  run_one.sh             one measurement: restore, W run, restore, WM run
  verify_db.sh           checks on the loaded database
  package.sh             pack the results into an archive
analysis/
  parse_runs.py          raw logs -> results/csv/runs.csv, summary.csv (does the WM − W subtraction)
  check_results.py       sanity checks on every run                -> results/csv/checks.txt
  plot_results.py        figures and Markdown tables               -> <results>/figures/, <results>/tables/
  slide_charts.py        the charts used in the midway slides      -> results/figures/slides/
  final_charts.py        the charts used in the final slides       -> results_mac/figures/slides/
  suggestion_charts.py   the charts for the suggestions' slides    -> results_mac/figures/slides/
  disk_latency.py        random 4 KB read latency of the disk with direct I/O -> load/disk_latency.txt
  summarize.py, choose_reads.py, verify_db.py, rusage_run.py       helpers
tools/lockstat/          library that times contended pthread mutex waits
                         (lockstat.c: Linux, LD_PRELOAD; lockstat_macos.c: macOS, DYLD_INSERT_LIBRARIES)
docs/
  RESULTS_MAC.md         final results (MacBook Pro M4) and both machines compared
  RESULTS.md             midway results (2-core VM), with explanations
  REQUIREMENTS_TRACE.md  setup document line by line -> flag, script, check
results/                 midway run on the VM (246 measurements)
  env.txt, build_info.txt, build.log   machine, RocksDB commit, compiler flags
  load/                  load log, OPTIONS, RocksDB LOG, sst_dump properties, db_summary.json
  calibration.zip        the short runs that chose the lookups per point
  raw.zip                raw/<config>/rep<k>/: db_bench output and everything needed to repeat the run
  csv/                   runs.csv, summary.csv, checks.txt
  tables/                one Markdown table per experiment, lock_wait.md, summary.md
  figures/               one figure per experiment (PNG and PDF), slides/
results_lockstat/        separate lock-wait pass (36 runs, LRU mutex waits); raw logs in raw.zip
results_mac/             final run on the MacBook Pro M4 (459 measurements), same layout as results/
results_mac_lockstat/    lock-wait pass on the Mac (90 runs); raw logs in raw.zip
results_mac_1m/          E2M and E3M on the 1M-key DB (132 measurements), with its load report
results_mac_1m_lockstat/ lock-wait pass for E2M and E3M (38 runs)
results_smoke/           output of the smoke test; raw logs in raw.zip
```

## How one measurement works

Implemented in [`scripts/run_one.sh`](scripts/run_one.sh); the numbers are
extracted by [`analysis/parse_runs.py`](analysis/parse_runs.py).

1. Restore the database from the backup, so every run starts from the
   identical LSM tree.
2. **W run**: `--benchmarks=readrandom,stats`, the warm-up alone.
3. Restore again.
4. **WM run**: `--benchmarks=readrandom,stats,readrandom,stats`, the same
   warm-up followed by the measured phase.

Throughput and the latency percentiles come from the second `readrandom` of the
WM run. The statistics tickers (`rocksdb.block.cache.{data,index,filter}.{hit,miss}`)
are cumulative for the whole process, are printed only when db_bench exits, and
are not cleared by `resetstats`, so the measured phase's tickers are **WM − W**.
With `seed=42` both warm-ups look up exactly the same keys. All 990 runs (246
on the VM, 744 on the Mac) pass the checks in `csv/checks.txt`
([VM](results/csv/checks.txt), [Mac](results_mac/csv/checks.txt)): lookups =
threads × reads, the cache type, size and shard count that RocksDB actually
applied (from its LOG), direct reads on, 1-thread repetitions agreeing to within
0.035 % of the accesses, and a multi-thread subtraction error of at most 0.21 %.

The number of lookups per thread (`--reads`) is chosen per point by
[`scripts/04_calibrate_reads.sh`](scripts/04_calibrate_reads.sh) so that the
warm-up fills the cache and every phase lasts at least 10 s. All cache types at a
point use the same value, so they look up the same keys.

## Deviations from the setup document, and decisions

Measured differently from what the document expects:

* **Index size.** The index is 22.7 MiB, not about 60 MB (RocksDB 11.8.1
  shortens index keys). Index + filter = 34.8 MiB, so the document's conclusion
  still holds: no fit at 32 MB, a fit at 128 MB.
* **E2 is not fully cached.** 2 GB holds only about 40 % of the 4.8 GiB of data
  blocks, so with uniform keys 60 % of data-block lookups still miss.
* **Up to #cores.** The VM has 2 cores, so there E2 and E3 stop at 2 threads;
  the Mac run goes to 10 (4 performance + 6 efficiency cores).
* **E2F and E3F added.** Because 2 GB is not fully cached, the Mac run repeats
  E2 and E3 with the whole DB in a 6 GB cache.
* **E0N and E4N** (suggestion 3) are the only runs with
  `cache_index_and_filter_blocks=false`; they reuse the `--reads` of E0 and E4.
* **CPU cycles.** The VM exposes no hardware performance counters, so there CPU
  cost is CPU time per lookup; the Mac reports cycles and instructions too.

Decisions where the document is silent:

* "Skewed" = `read_random_exp_range=10`, the middle of the document's list.
* Outside E3, each cache uses its own default number of shards, always set
  explicitly with `cache_numshardbits` (LRU: 64; HCC: one per 32 MB).
* `--reads` per point by calibration (see above).
* Warm-up counts come from a separate warm-up-only run (W).
* The load runs `flush` before `waitforcompaction`, because with the WAL off
  the last memtable would otherwise be flushed only when the DB closes.

## How to reproduce

After downloading the repository from GitHub, make the scripts executable
once: `chmod +x scripts/*.sh`.

### What you need

* Linux, with the data directory on **ext4 or xfs** (direct I/O)
* about **12 GB free** for the data (DB ~5.2 GB plus one backup copy) and
  ~3 GB for the RocksDB build
* RAM: 2 GB block cache plus a few hundred MB (an 8 GB machine is enough)
* `g++` (C++20), `make`, `git`, `libgflags-dev`, the compression headers
  (`libsnappy-dev liblz4-dev libzstd-dev zlib1g-dev libbz2-dev`; the runs use no
  compression, but RocksDB 11.8.1 does not compile in release mode without
  Snappy), `rsync`, `python3` with `pandas` and `matplotlib`
* For E2 and E3, as many CPU cores as possible (threads never exceed the cores)

Ubuntu/Debian:

```bash
sudo apt-get install build-essential git libgflags-dev libsnappy-dev liblz4-dev \
     libzstd-dev zlib1g-dev libbz2-dev rsync python3-pandas python3-matplotlib
```

### Steps

```bash
./scripts/00_env_info.sh              # record CPU, RAM, disk, kernel   -> results/env.txt
./scripts/01_build_rocksdb.sh         # RocksDB v11.8.1 release build   -> rocksdb/db_bench
./scripts/02_load_db.sh               # 10M keys, verify, back up       -> data/db_backup
./scripts/03_smoke_test.sh            # one-minute pipeline check       -> results_smoke/
./scripts/04_calibrate_reads.sh       # lookups per thread per point    -> results/reads.tsv
./scripts/05_run_experiments.sh --dry-run    # list every configuration
./scripts/05_run_experiments.sh              # E0..E4, 3 repetitions each (resumable)
python3 analysis/parse_runs.py               # -> results/csv/runs.csv, summary.csv
python3 analysis/check_results.py            # sanity checks -> results/csv/checks.txt
python3 analysis/plot_results.py             # -> results/figures, results/tables
```

Optional lock-wait pass, after the main runs:
`LOCKSTAT=1 RESULTS=$PWD/results_lockstat READS_FILE=$PWD/results/reads.tsv REPS=1 ./scripts/05_run_experiments.sh E2 E3 E4`,
then `python3 analysis/parse_runs.py results_lockstat`.

* Put the data on another disk with `DATA_ROOT=/path ./scripts/...` (use the
  same value for every step).
* Run a subset with `./scripts/05_run_experiments.sh E1 E4`.
* The experiment script skips finished repetitions, so it can be stopped
  (Ctrl-C, `touch results/STOP`, or `STOP_AFTER_MIN=120`) and started again.
* On a new machine, rerun steps 00–04: the calibration is machine-specific.

### Output

After unzipping `results/raw.zip` inside `results/`, every run has its own folder:

```
results/raw/<config>/rep<k>/
  w.log, wm.log          db_bench output of the W and WM runs (*.log.err: its stderr)
  *.cmd                  the exact db_bench command
  *.OPTIONS              the full RocksDB options file
  *.LOG.gz               RocksDB's own LOG
  *.rusage.json          CPU time of the process
  meta.json              configuration and timing
```

`<config>` = `<cache_type>__c<MB>M__s<shard bits>__r<pool ratio>__t<threads>__x<read_random_exp_range>__n<reads per thread>`.
For example, `lru_cache__c64M__s6__r0.5__t1__x0__n…` is LRUCache, 64 MB,
2⁶ = 64 shards, pool ratio 0.5, 1 thread, uniform keys.

## Running on macOS (Apple Silicon)

The same scripts run on a Mac with Apple Silicon, which has many more cores
than the 2-vCPU VM and hardware cycle counters. They detect macOS and change
only how things are done, not what is measured:

| | Linux | macOS |
|---|---|---|
| direct I/O (`use_direct_reads`) | `O_DIRECT` | `fcntl(F_NOCACHE)` (RocksDB's own macOS path) |
| restoring the DB before each run | `rsync` | APFS clone (`cp -c`): instant, and the clone starts with no cached pages |
| CPU cycles and instructions | `perf stat` (`PERF=1`) | `/usr/bin/time -l`, always on |
| mutex wait time (`LOCKSTAT=1`) | `LD_PRELOAD` + `lockstat.c` | `DYLD_INSERT_LIBRARIES` + `lockstat_macos.c` |
| data directory | `data/` | `data.noindex/` (not indexed by Spotlight, excluded from Time Machine) |
| results | `results/`, `results_lockstat/` | `results_mac/`, `results_mac_lockstat/` |

Threads never exceed the physical cores (`hw.physicalcpu`); on Apple Silicon
these are performance and efficiency cores together, and `results_mac/env.txt`
records how many of each.

The Mac run also adds three experiments that the 2-vCPU VM could not do:

* **E2F**: E2 with the whole DB in a 6 GB cache (`FULL_CACHE_MB`), loaded by
  one sequential pass (`readtocache`) before the measured lookups. This is the
  "fully cached" case the setup document intends for E2 (2 GB holds only
  ~40 % of the data blocks), where only CPU and locking can differ.
* **E3F**: E3 with the whole DB in the cache, so the shard sweep measures
  locking alone.
* **E5**: scan resistance (lecture 4). 512 MB cache, 1 thread, skewed lookups
  (`read_random_exp_range=10`); then no scan, a sequential scan of 1M keys
  (about the cache size), or a scan of the whole DB; then the measured lookups.

```bash
xcode-select --install
brew install bash gflags snappy lz4 zstd make     # then open a new terminal
./scripts/00_env_info.sh
./scripts/01_build_rocksdb.sh
./scripts/02_load_db.sh
./scripts/03_smoke_test.sh
caffeinate -i -s ./scripts/run_all.sh             # several hours: plugged in, lid open
```

`run_all.sh` calibrates, runs every experiment, does the lock-wait pass,
parses the results and packs them into one zip.

The instructor's suggestions after the midway report run afterwards, on the
same Mac (about 2.5 hours):

```bash
caffeinate -i -s ./scripts/run_suggestions.sh
```

It runs E0N, E4N and E1X on the main DB (results added to `results_mac/`),
loads a 1M-key DB into `data_1m.noindex/`, runs E2M and E3M with a 1 GB cache
(`results_mac_1m/`) and their lock-wait pass (`results_mac_1m_lockstat/`).

## Not included

* **The database** (about 5 GB, plus a 5 GB backup): rebuilt by
  `scripts/02_load_db.sh`.
* **RocksDB itself**: `scripts/01_build_rocksdb.sh` clones v11.8.1 (commit
  `abeebd9630f11bd08c28b7bd43c7bdfc62050654`) and builds `db_bench`; the exact
  compiler flags are in [`results/build_info.txt`](results/build_info.txt).
