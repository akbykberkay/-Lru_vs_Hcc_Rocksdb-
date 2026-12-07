#!/usr/bin/env python3
"""Slide-sized charts for the final deck, from the MacBook Pro (M4) result sets.

usage: final_charts.py RESULTS_DIR LOCK_RESULTS_DIR OUT_DIR [FONT_DIR]

RESULTS_DIR is the main result set (results_mac), LOCK_RESULTS_DIR the separate
lock-timing pass (results_mac_lockstat). Each panel is 1664 px wide on the slide,
rendered at 2x. Charts carry no legend: the slide shows one (same colors and
markers). Every value is the mean of the repetitions; whiskers span min..max.
"""
import os
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import pandas as pd  # noqa: E402
from matplotlib import font_manager  # noqa: E402
from matplotlib.ticker import FuncFormatter  # noqa: E402

RESULTS, LOCKS, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
FONT_DIR = sys.argv[4] if len(sys.argv) > 4 else None
os.makedirs(OUT, exist_ok=True)

family = "DejaVu Sans"
if FONT_DIR and os.path.isdir(FONT_DIR):
    for f in os.listdir(FONT_DIR):
        if f.endswith(".ttf"):
            font_manager.fontManager.addfont(os.path.join(FONT_DIR, f))
    family = "IBM Plex Sans"

INK, INK2, MUTED, GRID, AXIS = "#13212B", "#3D4A54", "#56626A", "#E1E0D9", "#C3C2B7"
LRU, AUTO, FIXED = "lru_cache", "auto_hyper_clock_cache", "fixed_hyper_clock_cache"
C = {LRU: "#2a78d6", AUTO: "#eb6834", FIXED: "#1baf7a"}
M = {LRU: "o", AUTO: "s", FIXED: "D"}
ORDER = [LRU, AUTO, FIXED]

plt.rcParams.update({
    "font.family": family, "font.size": 18, "axes.titlesize": 20, "axes.titleweight": "semibold",
    "axes.titlecolor": INK, "axes.titlelocation": "left", "axes.titlepad": 14,
    "axes.labelsize": 18, "axes.labelcolor": INK2, "axes.edgecolor": AXIS, "axes.linewidth": 1.0,
    "axes.grid": True, "axes.axisbelow": True, "grid.color": GRID, "grid.linewidth": 1.0,
    "xtick.color": AXIS, "ytick.color": AXIS, "xtick.labelcolor": INK2, "ytick.labelcolor": INK2,
    "xtick.labelsize": 18, "ytick.labelsize": 18, "axes.spines.top": False, "axes.spines.right": False,
    "figure.facecolor": "white", "axes.facecolor": "white", "savefig.facecolor": "white",
})

S = pd.read_csv(os.path.join(RESULTS, "csv", "summary.csv"))
L = pd.read_csv(os.path.join(LOCKS, "csv", "summary.csv"))


def in_exp(e, df=S):
    return df[df.experiments.fillna("").str.split("+").apply(lambda s: e in s)]


def num(v, _pos=None):
    if v >= 1e6:
        return f"{v / 1e6:g}M"
    return f"{v / 1000:g}K" if v >= 1000 else f"{v:g}"


def pct(v, _pos=None):
    return f"{100 * v:g}%"


NUM, PCT = FuncFormatter(num), FuncFormatter(pct)


def save(fig, name):
    fig.savefig(os.path.join(OUT, name), dpi=200, facecolor="white")
    plt.close(fig)
    print("wrote", name)


def figure(ncols, height=4.7):
    fig, axes = plt.subplots(1, ncols, figsize=(16.64, height), squeeze=False)
    fig.subplots_adjust(left=0.06, right=0.99, top=0.86, bottom=0.17, wspace=0.22)
    return fig, axes[0]


def whisker(r, metric, m):
    return [[max(0, m - r[f"{metric}_min"])], [max(0, r[f"{metric}_max"] - m)]]


def grouped_bars(ax, d, xcol, xvals, metric, width=0.24):
    for i, ct in enumerate(ORDER):
        for j, xv in enumerate(xvals):
            r = d[(d.cache_type == ct) & (d[xcol] == xv)]
            if r.empty:
                continue
            r = r.iloc[0]
            m = r[f"{metric}_mean"]
            x = j + (i - 1) * width
            ax.bar(x, m, width=width * 0.86, color=C[ct], zorder=2)
            ax.errorbar(x, m, yerr=whisker(r, metric, m), color=INK2, elinewidth=1.6, capsize=0, zorder=3)
    ax.set_xticks(range(len(xvals)))
    ax.grid(axis="x", visible=False)


def lines(ax, d, xcol, metric, logx=False, dodge=0.15):
    for i, ct in enumerate(ORDER):
        r = d[d.cache_type == ct].sort_values(xcol)
        if r.empty:
            continue
        xs = r[xcol].astype(float).tolist()
        xs = [x * 2 ** (0.05 * (i - 1)) for x in xs] if logx else [x + dodge * (i - 1) for x in xs]
        m = r[f"{metric}_mean"]
        err = [(m - r[f"{metric}_min"]).clip(lower=0), (r[f"{metric}_max"] - m).clip(lower=0)]
        ax.errorbar(xs, m, yerr=err, color=C[ct], marker=M[ct], ms=11, mec="white", mew=2.2,
                    lw=3.2, elinewidth=1.8, capsize=0, zorder=3)
    if logx:
        ax.set_xscale("log", base=2)
        ax.minorticks_off()


SKEW = [(0, "uniform"), (10, "skewed")]
THREADS = [1, 2, 4, 8, 10]

# ---------------------------------------------------------------- E0: priority-pool ratio, 64 MB, 1 thread
d = in_exp("E0")
fig, ax = figure(3)
for k, (x, name) in enumerate(SKEW):
    grouped_bars(ax[k], d[d.read_random_exp_range == x], "high_pri_pool_ratio", [0.0, 0.5, 1.0], "throughput_ops")
    ax[k].set_title(f"Throughput, {name} (ops/s)")
    ax[k].yaxis.set_major_formatter(NUM)
grouped_bars(ax[2], d[d.read_random_exp_range == 0], "high_pri_pool_ratio", [0.0, 0.5, 1.0], "index_miss_ratio")
ax[2].set_title("Index-block miss ratio, uniform")
ax[2].yaxis.set_major_formatter(PCT)
u = d[d.read_random_exp_range == 0]
lru = u[u.cache_type == LRU].sort_values("high_pri_pool_ratio")
hcc_max = u[u.cache_type != LRU].groupby("high_pri_pool_ratio").index_miss_ratio_mean.max()
for j, (ratio, v) in enumerate(zip(lru.high_pri_pool_ratio, lru.index_miss_ratio_mean)):
    label = f"{100 * v:.1f}%" if v >= 0.001 else f"{100 * v:.2f}%"
    if v > hcc_max[ratio]:  # taller than its neighbours: centred, on a white box so no gridline crosses it
        ax[2].text(j - 0.24, v + 0.003, label, ha="center", va="bottom", fontsize=17, color=INK, zorder=4,
                   bbox=dict(boxstyle="square,pad=0.15", facecolor="white", edgecolor="none"))
    else:  # next to taller bars: end at the bar's right edge so the text stays clear of them
        ax[2].text(j - 0.24 + 0.103, v + 0.003, label, ha="right", va="bottom", fontsize=17, color=INK, zorder=4)
ax[2].set_ylim(0, 0.22)
for a in ax:
    a.set_xlim(-0.62, 2.48)
    a.set_xticklabels(["0", "0.5", "1"])
    a.set_xlabel("cache_high_pri_pool_ratio")
save(fig, "e0.png")

# ---------------------------------------------------------------- E1: cache size, 1 thread
d = in_exp("E1")
fig, ax = figure(2)
for k, (x, name) in enumerate(SKEW):
    lines(ax[k], d[d.read_random_exp_range == x], "cache_mb", "throughput_ops", logx=True)
    ax[k].set_title(f"Throughput, {name} (ops/s)")
    ax[k].set_xticks([32, 128, 512, 2048], ["32 MB", "128 MB", "512 MB", "2 GB"])
    ax[k].yaxis.set_major_formatter(NUM)
    ax[k].set_ylim(0, None)
    ax[k].set_xlabel("block cache size")
save(fig, "e1.png")

# ---------------------------------------------------------------- E4: skew, 64 MB, 1 and 10 threads
d = in_exp("E4")
fig, ax = figure(2)
for k, t in enumerate(sorted(d.threads.unique())):
    lines(ax[k], d[d.threads == t], "read_random_exp_range", "throughput_ops")
    ax[k].set_title(f"Throughput, {t} thread{'s' if t > 1 else ''} (ops/s)")
    ax[k].set_xticks([0, 5, 10, 20], ["0 (uniform)", "5", "10", "20"])
    ax[k].yaxis.set_major_formatter(NUM)
    ax[k].set_ylim(0, None)
    ax[k].set_xlabel("read_random_exp_range")
save(fig, "e4.png")

# ---------------------------------------------------------------- E2 / E2F: threads, 2 GB and fully cached
for exp, name in [("E2", "e2.png"), ("E2F", "e2f.png")]:
    d = in_exp(exp)
    fig, ax = figure(2)
    for k, (x, kname) in enumerate(SKEW):
        lines(ax[k], d[d.read_random_exp_range == x], "threads", "throughput_ops", dodge=0.12)
        ax[k].set_title(f"Throughput, {kname} (ops/s)")
        ax[k].set_xticks(THREADS)
        ax[k].set_xlim(0.4, 10.6)
        ax[k].yaxis.set_major_formatter(NUM)
        ax[k].set_ylim(0, None)
        ax[k].set_xlabel("reader threads")
    if exp == "E2F":  # the M4's 4 performance cores: threads 5-10 land on efficiency cores
        for a in ax:
            a.axvline(4, color=AXIS, lw=1.4, zorder=1)
            a.text(4.15, 0.04, "4 performance cores", transform=a.get_xaxis_transform(), fontsize=16,
                   color=MUTED, ha="left", va="bottom")
    save(fig, name)

# ---------------------------------------------------------------- CPU: cycles per lookup and LRU lock wait (fully cached)
d = in_exp("E2F")
d = d[d.read_random_exp_range == 0]
fig, ax = figure(2)
lines(ax[0], d, "threads", "cycles_per_op", dodge=0.12)
ax[0].set_title("CPU cycles per lookup, uniform")
ax[0].set_xticks(THREADS)
ax[0].set_xlim(0.4, 10.6)
ax[0].set_ylim(0, 28000)
ax[0].yaxis.set_major_formatter(NUM)
ax[0].set_xlabel("reader threads")
lk = in_exp("E2F", L)
lk = lk[(lk.cache_type == LRU) & (lk.read_random_exp_range == 0)].sort_values("threads")
vals = lk.lock_wait_share_mean.tolist()
ax[1].bar(range(len(vals)), vals, width=0.6, color=C[LRU], zorder=2)
for i, v in enumerate(vals):
    ax[1].text(i, v + 0.004, f"{100 * v:.1f}%", ha="center", va="bottom", fontsize=18, color=INK)
ax[1].set_xticks(range(len(vals)), [f"{int(t)} threads" for t in lk.threads])
ax[1].set_title("LRU reader time spent waiting for a shard mutex")
ax[1].yaxis.set_major_formatter(PCT)
ax[1].set_ylim(0, 0.22)
ax[1].grid(axis="x", visible=False)
save(fig, "cpu.png")

# ---------------------------------------------------------------- E3 / E3F: shards at 10 threads, uniform keys
order = [(LRU, 0), (LRU, 2), (LRU, 4), (LRU, 6), (AUTO, 0), (AUTO, 2), (FIXED, 0), (FIXED, 2)]
pos = [0, 1, 2, 3, 4.6, 5.6, 7.2, 8.2]
fig, ax = figure(2)
fig.subplots_adjust(bottom=0.21)
for k, (exp, title) in enumerate([("E3", "1 GB cache, I/O-bound (ops/s)"), ("E3F", "6 GB cache, fully cached (ops/s)")]):
    dd = in_exp(exp)
    dd = dd[dd.read_random_exp_range == 0]
    for p, (ct, bits) in zip(pos, order):
        r = dd[(dd.cache_type == ct) & (dd.shard_bits == bits)].iloc[0]
        m = r.throughput_ops_mean
        ax[k].bar(p, m, width=0.78, color=C[ct], zorder=2)
        ax[k].errorbar(p, m, yerr=whisker(r, "throughput_ops", m), color=INK2, elinewidth=1.6, capsize=0, zorder=3)
    ax[k].set_xticks(pos, ["1", "4", "16", "64", "1", "4", "1", "4"])
    for gx, label in [(1.5, "LRU"), (5.1, "HCC auto"), (7.7, "HCC fixed")]:
        ax[k].text(gx, -0.2, label, transform=ax[k].get_xaxis_transform(), ha="center", va="top",
                   fontsize=18, color=INK2)
    ax[k].set_title(title)
    ax[k].yaxis.set_major_formatter(NUM)
    ax[k].grid(axis="x", visible=False)
save(fig, "e3f.png")

# ---------------------------------------------------------------- E5: scans, 512 MB, 1 thread, skewed
d = in_exp("E5")
VAR = ["base", "scan", "scanall"]
fig, ax = figure(2)
for i, ct in enumerate(ORDER):
    r = d[d.cache_type == ct].set_index("variant").loc[VAR]
    xs = [j + 0.06 * (i - 1) for j in range(3)]
    base = r.loc["base", "throughput_ops_mean"]
    m = r.throughput_ops_mean / base
    err = [(m - r.throughput_ops_min / base).clip(lower=0), (r.throughput_ops_max / base - m).clip(lower=0)]
    ax[0].errorbar(xs, m, yerr=err, color=C[ct], marker=M[ct], ms=11, mec="white", mew=2.2, lw=3.2,
                   elinewidth=1.8, capsize=0, zorder=3)
    mr = r.data_miss_ratio_mean
    err = [(mr - r.data_miss_ratio_min).clip(lower=0), (r.data_miss_ratio_max - mr).clip(lower=0)]
    ax[1].errorbar(xs, mr, yerr=err, color=C[ct], marker=M[ct], ms=11, mec="white", mew=2.2, lw=3.2,
                   elinewidth=1.8, capsize=0, zorder=3)
ax[0].set_title("Throughput relative to no scan")
ax[0].set_ylim(0.9, 1.02)
ax[0].yaxis.set_major_formatter(FuncFormatter(lambda v, _p: f"{100 * v:.0f}%"))
ax[1].set_title("Data-block miss ratio")
ax[1].set_ylim(0.46, 0.56)
ax[1].yaxis.set_major_formatter(FuncFormatter(lambda v, _p: f"{100 * v:.0f}%"))
for a in ax:
    a.set_xticks(range(3), ["no scan", "after 1M-key scan", "after full scan"])
    a.set_xlim(-0.35, 2.35)
    a.grid(axis="x", visible=False)
save(fig, "e5.png")

# ---------------------------------------------------------------- latency: p50 / p99 / p99.9 in three regimes
LAT = [("lat_p50_us", "p50"), ("lat_p99_us", "p99"), ("lat_p999_us", "p99.9")]
fig, ax = figure(3)
for k, (exp, flt, title) in enumerate([
        ("E4", {"threads": 1, "read_random_exp_range": 0}, "64 MB, 1 thread (µs)"),
        ("E2F", {"threads": int(in_exp("E2F").threads.max()), "read_random_exp_range": 0},
         f"Fully cached, {int(in_exp('E2F').threads.max())} threads (µs)"),
        ("E5", {"variant": "scanall"}, "After a full scan (µs)")]):
    d = in_exp(exp)
    for col, val in flt.items():
        d = d[d[col] == val]
    for i, ct in enumerate(ORDER):
        r = d[d.cache_type == ct].iloc[0]
        for j, (m, _) in enumerate(LAT):
            v = r[f"{m}_mean"]
            x = j + (i - 1) * 0.24
            ax[k].bar(x, v, width=0.24 * 0.86, color=C[ct], zorder=2)
            ax[k].errorbar(x, v, yerr=whisker(r, m, v), color=INK2, elinewidth=1.6, capsize=0, zorder=3)
    ax[k].set_xticks(range(len(LAT)), [lbl for _, lbl in LAT])
    ax[k].set_title(title)
    ax[k].grid(axis="x", visible=False)
    ax[k].yaxis.set_major_formatter(FuncFormatter(lambda v, _p: f"{v:,.0f}"))
save(fig, "latency.png")
