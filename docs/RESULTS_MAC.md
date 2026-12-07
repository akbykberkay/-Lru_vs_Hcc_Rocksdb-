# Final results: MacBook Pro M4, and both machines compared (7 Dec 2026)

The midway results ([RESULTS.md](RESULTS.md)) came from a 2-vCPU cloud VM. For
the final results the same scripts ran on a **MacBook Pro with an Apple M4**,
which has 10 cores and hardware cycle counters, and three experiments were
added: **E2F** and **E3F** (the whole database in the cache) and **E5** (scans).

| | Cloud VM (midway) | MacBook Pro M4 (final) |
|---|---|---|
| CPU | 2 vCPUs, Xeon 2.1 GHz | 10 cores: 4 performance + 6 efficiency |
| RAM | 7.8 GiB | 16 GB |
| Disk, random 4 KB read without the OS cache | 36 µs median (`O_DIRECT`, ext4 on virtio) | 85 µs median (`F_NOCACHE`, APFS SSD) |
| Threads | 1, 2 | 1, 2, 4, 8, 10 |
| Experiments | E0–E4 | E0–E4, E2F, E3F, E5 |
| Measurements | 82 configurations × 3 = 246 | 153 configurations × 3 = 459, plus 95 × 3 = 285 for the instructor's suggestions |
| Lock-timing pass | 36 runs | 90 + 38 runs |
| Results | [`results/`](../results) | [`results_mac/`](../results_mac), [`results_mac_1m/`](../results_mac_1m) |

Same RocksDB (v11.8.1, commit `abeebd96`), same `db_bench` flags, same
database: the Mac's load produced 5,147 SST files (VM: 5,172) with the same
1,253,338 data blocks and the same 34.8 MiB of index and filter blocks.

Every value below is the mean of 3 repetitions. "Skewed" means
`read_random_exp_range=10`. Percentages compare HyperClockCache (HCC, auto and
fixed) with LRUCache (LRU, `cache_high_pri_pool_ratio=0.5`, 64 shards) unless
stated otherwise. All tables: [`results_mac/tables/`](../results_mac/tables);
figures: [`results_mac/figures/`](../results_mac/figures).

## Checks on the Mac run

From [`results_mac/csv/checks.txt`](../results_mac/csv/checks.txt):

* all 459 runs: measured lookups = threads × reads; the cache type, capacity and
  shard bits RocksDB applied match the request; direct reads are on;
* 1-thread repetitions have identical miss counts (63 of 63 configurations);
* the warm-up subtraction (WM − W) is accurate to 4.1 × 10⁻⁴ of the accesses;
* the fully cached runs (E2F, E3F) have no data-block misses;
* throughput varies across repetitions by 1.1 % (median coefficient of
  variation); the largest spreads (7–16 %) are in a few fully cached and
  10-thread configurations where one repetition was slower, probably because
  the scheduler put it on efficiency cores.

## Key findings

1. **Small caches (32–64 MB): LRU wins by 10–26 %.** LRU's high-priority pool
   keeps index and filter blocks cached; HCC has no pools and only starts these
   blocks at a higher CLOCK count, so it misses more of them, and every miss is
   an 85 µs disk read (E0, E1, E4). On the VM, where a read costs 36 µs, the
   gap was 6–16 % at 64 MB. With the index and filter blocks outside the cache
   (E4N) the gap with uniform keys disappears, and between 64 and 128 MB it
   shrinks as they fit more easily (E1X).
2. **Disk-bound, metadata cached: within a few percent.** With uniform keys the
   caches stay within ±3 % from 512 MB up, at 1–10 threads (E1, E2, E3). With
   skewed keys HCC is up to 11 % slower, because a block that is hit moves into
   LRU's high-priority pool, which keeps hot data blocks longer (E1 at 128 MB,
   E2, E5, E4N); with the pool ratio at 0, LRU misses as many data blocks as
   HCC (E0N).
3. **Fully cached with many threads: HCC is 1.5–1.7× faster.** At 10 threads
   LRU readers spend 18 % of their time waiting for a shard mutex (61 % with a
   single shard), and an LRU lookup costs 25K CPU cycles instead of 16–17K
   (E2F, E3F). A 1M-key DB in a 1 GB cache gives the same picture (E2M, E3M).
   HCC lookups take no mutex.
4. **Scans: LRU is scan-resistant, HCC loses 5–6 %.** After a scan of the whole
   database through a 512 MB cache, LRU's miss ratios do not move; HCC misses
   1.3 points more data blocks (E5).

In the lecture's terms: HyperClockCache's CPU advantage pays off when lookups
are CPU-bound (cached data, many threads). It does not pay when the cache is
small, when index and filter blocks barely fit, or when scans pass through the
cache; there LRU's placement wins.

## E0: 64 MB cache, 1 thread, `cache_high_pri_pool_ratio` 0 / 0.5 / 1

![E0](../results_mac/figures/slides/e0.png)

From ratio 0 to 1, LRU's index-block miss ratio falls from 18.4 % to 0.02 % and
its throughput rises 62 % (uniform, 6,476 → 10,486 ops/s) and 81 % (skewed,
7,277 → 13,168). On the VM the same change gave 24 % and 39 %. HCC has no
pools: its throughput (6.8–6.9K uniform, 7.7–7.9K skewed) and miss counts do
not change with the ratio. At ratio 0, HCC is 5–8 % faster than LRU.
Table: [E0_ratio.md](../results_mac/tables/E0_ratio.md).

## E1: cache size, 1 thread

![E1](../results_mac/figures/slides/e1.png)

| cache | HCC vs LRU, uniform | HCC vs LRU, skewed | index miss LRU / HCC (uniform) |
|---|---|---|---|
| 32 MB | −11 % / −12 % | −10 % / −11 % | 40.4 % / 48.3 % |
| 128 MB | −3 % / −3 % | −8 % / −10 % | 0.02 % / 1.19 % |
| 512 MB | +1 % / 0 % | −1 % / −2 % | 0.01 % / 0.03 % |
| 2 GB | +3 % / +2 % | 0 % / +1 % | 0.00 % / 0.00 % |

(HCC auto / fixed.) At 32 MB the 34.8 MiB of index and filter blocks do not
fit. At 128 MB with skewed keys LRU also misses fewer data blocks (70.8 % vs
75.8 %). Table: [E1_cache_size.md](../results_mac/tables/E1_cache_size.md).

## E4: skew, 64 MB cache, 1 and 10 threads

![E4](../results_mac/figures/slides/e4.png)

HCC is 18–26 % slower with 1 thread and 12–17 % slower with 10 threads, at
every skew level. Index-block miss ratio: 4–7 % for LRU, 7–17 % for HCC.
Table: [E4_skew.md](../results_mac/tables/E4_skew.md).

## E2: threads, 2 GB cache

![E2](../results_mac/figures/slides/e2.png)

All three caches scale 7.6–8.4× from 1 to 10 threads. 60 % of data-block
lookups still miss with uniform keys, so the disk sets the pace. At 10 threads
HCC is 2–3 % slower (uniform) and 3–8 % slower (skewed); LRU readers wait for a
mutex less than 0.3 % of the time.
Table: [E2_threads.md](../results_mac/tables/E2_threads.md).

## E2F: threads, whole database cached (6 GB)

![E2F](../results_mac/figures/slides/e2f.png)

The 6 GB cache holds all 4.8 GiB of blocks, loaded by one sequential pass
(`readtocache`) before the measured lookups, so no lookup reads the disk.

| threads | LRU (ops/s) | HCC auto | HCC fixed |
|---|---|---|---|
| 1 | 313,679 | +11 % | +8 % |
| 2 | 610,789 | +16 % | +21 % |
| 4 | 1,073,984 | +25 % | +30 % |
| 8 | 1,042,906 | +54 % | +62 % |
| 10 | 1,154,861 | +54 % | +66 % |

(Uniform keys; skewed: +68 % / +73 % at 10 threads.) Up to 4 threads, the
M4's performance cores, all three scale. From 4 to 10 threads LRU gains only
2–8 %, HCC 33–40 %.
Table: [E2F_threads_full.md](../results_mac/tables/E2F_threads_full.md).

### CPU cycles and lock waits

![CPU](../results_mac/figures/slides/cpu.png)

Cycles per lookup (M4 hardware counters, WM − W, uniform keys) grow from
12.0K to 25.2K for LRU between 1 and 10 threads, and from 11.1–11.5K to
16.3–17.1K for HCC. At 10 threads an LRU lookup executes 26 % more
instructions (24.6K vs 19.5K) at a lower IPC (0.98 vs 1.14–1.20). In the
separate lock-timing pass, LRU readers spend 2.0 %, 4.6 %, 14.9 % and 17.7 % of
their time waiting for a shard mutex at 2, 4, 8 and 10 threads.
Table: [lock_wait.md](../results_mac/tables/lock_wait.md).

## E3 and E3F: shards, 10 threads

![E3 and E3F](../results_mac/figures/slides/e3f.png)

* **1 GB cache (E3), disk-bound.** With uniform keys the shard count changes
  throughput by less than 1 % (LRU 102.1K–102.8K ops/s). With skewed keys one
  LRU shard loses 14 % against 64 shards (185K vs 216K), and its readers wait
  11 % of the time.
* **Whole DB cached (E3F), uniform keys.** LRU climbs from 143K ops/s with 1 shard to 335K,
  689K and 1.15M with 4, 16 and 64 shards; its readers wait 61 %, 52 %, 36 %
  and 18 % of the time. HCC reaches 1.90–1.98M with 1 or 4 shards: 13× a
  single LRU shard and 1.6–1.7× LRU with 64 shards.

Tables: [E3_shards.md](../results_mac/tables/E3_shards.md),
[E3F_shards_full.md](../results_mac/tables/E3F_shards_full.md).

## E5: scan resistance, 512 MB cache, 1 thread, skewed keys

![E5](../results_mac/figures/slides/e5.png)

Each phase has 1M lookups. Between the warm-up and the measured phase the WM
run does nothing (base), a `readseq` of 1M keys (scan) or a `readtocache` of the
whole database (scanall).

| scan before measuring | LRU | HCC auto | HCC fixed |
|---|---|---|---|
| none | 21,355 ops/s · 48.7 % data misses | 19,820 · 53.4 % | 19,587 · 53.6 % |
| 1M keys | −1.0 % · 48.9 % | −4.2 % · 54.5 % | −1.0 % · 54.6 % |
| whole DB | −0.1 % · 48.9 % | −5.8 % · 54.7 % | −4.9 % · 54.9 % |

A full scan leaves LRU unchanged and costs HCC 5–6 %; its index-block miss
ratio rises from 0.01 % to 0.44 %. The 1M-key scan costs about 1 %; HCC auto's
4.2 % is within its run-to-run spread (−0.9 % to −8.1 %). Even without a scan
LRU misses fewer data blocks and HCC is 7–8 % slower. This is larger than in E1
at the same point (−1 to −2 %), where each phase had only 210K lookups:
LRU's promotion rule needs a longer warm-up to collect the hot blocks in its
high-priority pool. Table: [E5_scans.md](../results_mac/tables/E5_scans.md).

## The instructor's suggestions

After the midway report the instructor suggested four follow-ups. All four ran
on the Mac with the same scripts and checks (`scripts/run_suggestions.sh`):
95 more configurations × 3 repetitions, and a 38-run lock-timing pass. All 285
measurements pass the checks in `csv/checks.txt`, with one exception
explained at the end of this section.

| Suggestion | Run | Answer |
|---|---|---|
| 1. Build a 1M-key database and rerun E2 and E3 with a 1 GB cache | E2M, E3M | The same as E2F/E3F: HCC 1.6× faster at 10 threads; one LRU shard 12–13× slower than HCC |
| 2. Rerun E2 and E3 with 8 or more cores, to see where LRU's 64 shards stop being enough | E2, E3, E2F, E3F on 10 cores | Disk-bound: never (lock wait under 0.3 %). Fully cached: beyond 4 threads |
| 3. Rerun E0 and E4 at 64 MB with `cache_index_and_filter_blocks=false` | E0N, E4N | Uniform keys: the gap disappears (within 2 %). Skewed keys: HCC still 8–11 % slower, from data blocks |
| 4. Add 80 and 96 MB at skew 10 | E1X | HCC's deficit shrinks with size: 20, 18, 15, 9 % at 64, 80, 96, 128 MB (1 thread) |

### Suggestion 2: where 64 LRU shards stop being enough

With 64 shards, LRU readers wait for a shard mutex 2.0 %, 4.6 %, 14.9 % and
17.7 % of the time at 2, 4, 8 and 10 threads on the fully cached 10M-key DB
(E2F), and 1.3 %, 2.7 %, 13.0 % and 15.9 % on the 1M-key DB (E2M). Throughput
follows: LRU stops scaling after 4 threads, the M4's performance cores, while
HCC keeps scaling. With the disk in the way (1 or 2 GB of a 4.8 GiB database)
the wait stays under 0.3 % at 10 threads and 64 shards are enough.

### Suggestion 3: E0N and E4N, index and filter outside the cache

![E4N and E0N](../results_mac/figures/slides/e4n.png)

With `cache_index_and_filter_blocks=false` the index and filter blocks are
loaded into the table readers when the DB opens (35 MiB outside the cache's
budget), so the 64 MB cache holds data blocks only. The runs reuse the `--reads`
of E0 and E4, so they look up the same keys.

| 64 MB, HCC auto / fixed vs LRU | E4 (in the cache) | E4N (outside the cache) |
|---|---|---|
| 1 thread, uniform | −25 % / −25 % | 0 % / 0 % |
| 1 thread, skew 10 | −20 % / −20 % | −8 % / −8 % |
| 1 thread, skew 20 | −18 % / −18 % | −8 % / −8 % |
| 10 threads, uniform | −12 % / −12 % | +1 % / +2 % |
| 10 threads, skew 10 | −15 % / −15 % | −11 % / −11 % |
| 10 threads, skew 20 | −12 % / −12 % | −11 % / −11 % |

With uniform keys the gap is gone: it came from index and filter blocks. With
skewed keys a gap remains, from data blocks: at skew 10 and 1 thread LRU misses
73.1 % of them, HCC 80.1–80.2 %. E0N shows why. With
`cache_high_pri_pool_ratio=0` LRU has no high-priority pool and misses 80.0 %
of data blocks, as many as HCC, at the same speed (13,041 vs 12,921–13,154
ops/s). With a pool (0.5 or 1), a block that is hit moves into it, and LRU
misses only 73.1 % (14,185 and 14,291 ops/s). With uniform keys the ratio
changes nothing (10,555–10,624 ops/s). Tables: [E0N.md](../results_mac/tables/E0N.md),
[E4N.md](../results_mac/tables/E4N.md).

### Suggestion 4: E1X, 64 to 128 MB at skew 10

![E1X](../results_mac/figures/slides/e1x.png)

| cache | HCC auto / fixed vs LRU, 1 thread | 10 threads | index misses LRU / HCC, 1 thread | data misses LRU / HCC, 1 thread |
|---|---|---|---|---|
| 64 MB | −20 % / −20 % | −15 % / −15 % | 6.6 % / 14.3–14.5 % | 85.6 % / 87.3–87.4 % |
| 80 MB | −17 % / −18 % | −11 % / −11 % | 2.0 % / 7.0–7.1 % | 81.0 % / 83.8 % |
| 96 MB | −14 % / −15 % | −11 % / −11 % | 0.5 % / 3.4–3.6 % | 77.0 % / 80.7–81.0 % |
| 128 MB | −8 % / −10 % | −6 % / −8 % | 0.1 % / 0.9–1.0 % | 70.8 % / 75.8–76.0 % |

(64 MB: E4; 128 MB at 1 thread: E1.) As index and filter fit more easily,
HCC's index misses fall from 14 % to 1 % and its deficit shrinks; what remains
at 128 MB comes from data blocks, as in E4N. Table: [E1X.md](../results_mac/tables/E1X.md).

### Suggestion 1: E2M and E3M, a 1M-key DB in a 1 GB cache

![E2M and E3M](../results_mac/figures/slides/e2m.png)

The 1M-key DB has 466 SST files (0.48 GiB) on five levels and 3.5 MB of index
and filter blocks; its load report is in
[`results_mac_1m/load/`](../results_mac_1m/load). The 1 GB cache holds all of
it: the measured lookups have no data or index misses.

| threads | LRU (ops/s) | HCC auto | HCC fixed |
|---|---|---|---|
| 1 | 687,504 | +4 % | +7 % |
| 2 | 1,235,846 | +8 % | +10 % |
| 4 | 2,175,717 | +12 % | +15 % |
| 8 | 2,052,279 | +47 % | +49 % |
| 10 | 2,189,840 | +57 % | +59 % |

(Uniform keys; skewed: +59 % / +62 % at 10 threads.) As in E2F, LRU stops
scaling after 4 threads. At 10 threads its p99 latency is 21 µs, HCC's 5 µs.
With 1, 4, 16 and 64 shards LRU reaches 274K, 637K, 1.31M and 2.19M ops/s and
its readers wait 61 %, 50 %, 34 % and 16 % of the time; HCC reaches
3.36–3.45M with 1 or 4 shards. A lookup on this DB takes 6.8 mutex locks in LRU
(11.5 on the 10M-key DB, which has more levels and so more filter blocks); with
one shard it costs 98.7K CPU cycles against HCC's 9.1–9.3K. Tables:
[E2M](../results_mac_1m/tables/E2M_threads_1m.md),
[E3M](../results_mac_1m/tables/E3M_shards_1m.md),
[lock wait](../results_mac_1m/tables/lock_wait.md).

In the fixed-HCC 1-thread runs on this DB the cache-entry snapshot after the
warm-up differed in role breakdown between W and WM (5 of 6 runs), with the same
number of entries; the measured phase had no data or index misses, so the
subtraction is not affected.

## The two machines

| HCC auto / fixed vs LRU, throughput | VM, 2 vCPUs | Mac M4, 10 cores |
|---|---|---|
| E0: 64 MB, 1 thread, uniform | −16 % / −13 % | −25 % / −25 % |
| E4: 64 MB, all threads, uniform | −15 % / −13 % | −12 % / −12 % |
| E1: 32 MB, 1 thread, uniform | −8 % / −11 % | −11 % / −12 % |
| E1: 2 GB, 1 thread, uniform | +3 % / +8 % | +3 % / +2 % |
| E2: 2 GB, all threads, uniform | +2 % / +6 % | −2 % / −3 % |
| E2F: whole DB cached, 10 threads, uniform | not run | +54 % / +66 % |

The direction is the same on both machines; the margins differ for two
reasons:

* **A miss costs more on the Mac** (85 µs vs 36 µs), so the index misses of HCC
  in small caches cost more throughput.
* **A lookup is mostly CPU on the VM, mostly disk on the Mac.** At 1 GB a VM
  lookup spends 32 of its 58 µs on the CPU, a Mac lookup 10 of 97 µs. So one
  LRU shard instead of 64 costs 18 % (uniform) / 32 % (skewed) on the VM at
  2 threads, but 1 % / 14 % on the Mac at 10 threads; on the Mac the locking
  cost shows only when the data is cached.

## Limitations

* One laptop with two core types: threads 5–10 run on efficiency cores, which
  are slower for all three caches.
* Read-only workloads, as in the setup document.
* Lock waits are timed in a separate pass (1 repetition), because the timing
  library adds overhead; the throughput figures come from runs without it.
* Cycle and instruction counts (`/usr/bin/time -l`) cover the whole `db_bench`
  process, including background threads; the WM − W subtraction removes the
  load and warm-up.
