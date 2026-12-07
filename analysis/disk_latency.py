#!/usr/bin/env python3
"""Random 4 KB read latency of the disk under the DB, with direct I/O.

usage: disk_latency.py DB_DIR [N_READS]

Reads N_READS (default 2000) random, 4 KB-aligned 4 KB blocks from the SST
files of DB_DIR, the way RocksDB reads data blocks with use_direct_reads:
O_DIRECT on Linux, fcntl(F_NOCACHE) on macOS, so the OS page cache is not
used. Prints the median, mean, p90 and p99 in microseconds. Each read opens
no new file (all files are opened first), so the numbers are the device
latency plus a few microseconds of system-call and Python overhead.
"""
import glob
import mmap
import os
import random
import statistics
import sys
import time

BLOCK = 4096


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    db_dir = sys.argv[1]
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 2000
    files = [f for f in glob.glob(os.path.join(db_dir, "*.sst")) if os.path.getsize(f) >= BLOCK]
    if not files:
        print(f"no SST files in {db_dir}", file=sys.stderr)
        return 1
    rng = random.Random(42)
    sample = rng.sample(files, min(len(files), 200))
    fds, sizes = [], []
    for f in sample:
        if sys.platform == "darwin":
            import fcntl
            fd = os.open(f, os.O_RDONLY)
            fcntl.fcntl(fd, fcntl.F_NOCACHE, 1)
            method = "fcntl(F_NOCACHE)"
        else:
            fd = os.open(f, os.O_RDONLY | getattr(os, "O_DIRECT", 0))
            method = "O_DIRECT" if hasattr(os, "O_DIRECT") else "buffered (no O_DIRECT)"
        fds.append(fd)
        sizes.append(os.path.getsize(f))
    buf = mmap.mmap(-1, BLOCK)  # page-aligned buffer, as O_DIRECT requires
    lat = []
    for _ in range(n):
        i = rng.randrange(len(fds))
        off = rng.randrange(sizes[i] // BLOCK) * BLOCK
        t0 = time.perf_counter_ns()
        if hasattr(os, "preadv"):
            got = os.preadv(fds[i], [buf], off)
        else:
            got = len(os.pread(fds[i], BLOCK, off))
        lat.append((time.perf_counter_ns() - t0) / 1000.0)
        if got <= 0:
            print("short read", file=sys.stderr)
            return 1
    for fd in fds:
        os.close(fd)
    lat.sort()
    q = lambda p: lat[min(len(lat) - 1, int(p * len(lat)))]
    print(f"random {BLOCK // 1024} KB reads with {method}: n={n} "
          f"median={statistics.median(lat):.1f} us  mean={statistics.fmean(lat):.1f} us  "
          f"p90={q(0.90):.1f} us  p99={q(0.99):.1f} us")
    return 0


if __name__ == "__main__":
    sys.exit(main())
