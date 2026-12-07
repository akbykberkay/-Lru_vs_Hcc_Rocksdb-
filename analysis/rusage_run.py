#!/usr/bin/env python3
"""Run a command, save its output, and record its resource usage.

usage: rusage_run.py OUT_JSON OUT_LOG CMD [ARGS...]

stdout of CMD goes to OUT_LOG and stderr to OUT_LOG.err (kept apart so that
db_bench's progress messages cannot interleave with its results). OUT_JSON
gets the wall time and the child's rusage (user/system CPU seconds,
voluntary/involuntary context switches, block I/O operations, max RSS), so
CPU time per lookup can be computed for the measured phase (WM run minus
W run).

On macOS, run_one.sh starts db_bench under `/usr/bin/time -l`, which prints
the resource usage of db_bench itself to stderr, including the CPU cycles and
instructions the process used (Apple Silicon counters). When that report is
found at the end of OUT_LOG.err, its values replace wait4's (which then
describe the `time` process) and "cycles" and "instructions" are added.
"""
import json
import os
import re
import subprocess
import sys
import time

REAL_RE = re.compile(r"^\s*([\d.]+) real\s+([\d.]+) user\s+([\d.]+) sys\s*$", re.M)
COUNT_RE = re.compile(r"^\s*(\d+)\s+([a-z][a-z ()/-]+?)\s*$", re.M)


def parse_time_l(err_text):
    """Values of a macOS `/usr/bin/time -l` report, or None."""
    m = None
    for m in REAL_RE.finditer(err_text):
        pass  # the report is the last one in the file
    if m is None:
        return None
    rep = {"real_s": float(m.group(1)), "user_s": float(m.group(2)), "sys_s": float(m.group(3))}
    for c in COUNT_RE.finditer(err_text[m.end():]):
        rep[c.group(2)] = int(c.group(1))
    return rep


def main() -> int:
    if len(sys.argv) < 4:
        print(__doc__, file=sys.stderr)
        return 2
    out_json, out_log, cmd = sys.argv[1], sys.argv[2], sys.argv[3:]
    start = time.time()
    with open(out_log, "wb") as log, open(out_log + ".err", "wb") as err:
        proc = subprocess.Popen(cmd, stdout=log, stderr=err)
        _, status, ru = os.wait4(proc.pid, 0)
    wall = time.time() - start
    rc = os.waitstatus_to_exitcode(status)
    maxrss_kb = ru.ru_maxrss / 1024 if sys.platform == "darwin" else ru.ru_maxrss  # bytes on macOS
    record = {
        "returncode": rc,
        "wall_s": wall,
        "utime_s": ru.ru_utime,
        "stime_s": ru.ru_stime,
        "maxrss_kb": maxrss_kb,
        "nvcsw": ru.ru_nvcsw,
        "nivcsw": ru.ru_nivcsw,
        "inblock": ru.ru_inblock,
        "oublock": ru.ru_oublock,
        "minflt": ru.ru_minflt,
        "majflt": ru.ru_majflt,
        "start_epoch": start,
        "rusage_source": "wait4",
    }
    if cmd[0] == "/usr/bin/time":
        rep = parse_time_l(open(out_log + ".err", errors="replace").read())
        if rep:
            record.update({
                "utime_s": rep["user_s"],
                "stime_s": rep["sys_s"],
                "maxrss_kb": rep.get("maximum resident set size", 0) / 1024,  # bytes
                "nvcsw": rep.get("voluntary context switches", record["nvcsw"]),
                "nivcsw": rep.get("involuntary context switches", record["nivcsw"]),
                "inblock": rep.get("block input operations", record["inblock"]),
                "oublock": rep.get("block output operations", record["oublock"]),
                "rusage_source": "/usr/bin/time -l",
            })
            if "cycles elapsed" in rep:
                record["cycles"] = rep["cycles elapsed"]
            if "instructions retired" in rep:
                record["instructions"] = rep["instructions retired"]
            if "peak memory footprint" in rep:
                record["peak_footprint_mb"] = rep["peak memory footprint"] / 2**20
    with open(out_json, "w") as f:
        json.dump(record, f, indent=1)
    return rc


if __name__ == "__main__":
    sys.exit(main())
