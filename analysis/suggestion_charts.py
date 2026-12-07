#!/usr/bin/env python3
"""Slide charts for the instructor's suggestions (scripts/run_suggestions.sh).

usage: suggestion_charts.py MAIN_RESULTS SMALL_RESULTS SMALL_LOCK_RESULTS OUT_DIR [FONT_DIR]

  e4n.png   E4 with cache_index_and_filter_blocks=false (E4N): throughput vs skew,
            1 and max threads, next to E4 (setup document) in light lines; and
            E0N: throughput by cache_high_pri_pool_ratio, skewed, 1 thread
  e1x.png   E1X: 64-128 MB at skew 10, 1 and max threads (throughput, index misses)
  e2m.png   E2M and E3M on the 1M-key DB: threads (1 GB cache) and shards (max threads)
Same style as final_charts.py: the slide carries the legend.
"""
import os
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import pandas as pd  # noqa: E402
from matplotlib import font_manager  # noqa: E402
from matplotlib.ticker import FuncFormatter  # noqa: E402

MAIN, SMALL, SMALL_LOCK, OUT = sys.argv[1:5]
FONT_DIR = sys.argv[5] if len(sys.argv) > 5 else None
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


def load(d):
    p = os.path.join(d, "csv", "summary.csv")
    return pd.read_csv(p) if os.path.exists(p) else pd.DataFrame(columns=["experiments"])


S, SM, SL = load(MAIN), load(SMALL), load(SMALL_LOCK)


def in_exp(e, df):
    return df[df.experiments.fillna("").str.split("+").apply(lambda s: e in s)]


def num(v, _pos=None):
    if v >= 1e6:
        return f"{v / 1e6:g}M"
    return f"{v / 1000:g}K" if v >= 1000 else f"{v:g}"


NUM = FuncFormatter(num)
PCT = FuncFormatter(lambda v, _p: f"{100 * v:g}%")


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


def lines(ax, d, xcol, metric, dodge=0.12, faint=False):
    for i, ct in enumerate(ORDER):
        r = d[d.cache_type == ct].sort_values(xcol)
        if r.empty:
            continue
        xs = [x + dodge * (i - 1) for x in r[xcol].astype(float)]
        m = r[f"{metric}_mean"]
        if faint:  # reference series: thin, no markers, behind the main lines
            ax.plot(xs, m, color=C[ct], lw=2, alpha=0.35, zorder=2)
            continue
        err = [(m - r[f"{metric}_min"]).clip(lower=0), (r[f"{metric}_max"] - m).clip(lower=0)]
        ax.errorbar(xs, m, yerr=err, color=C[ct], marker=M[ct], ms=11, mec="white", mew=2.2,
                    lw=3.2, elinewidth=1.8, capsize=0, zorder=3)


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


# ---------------------------------------------------------------- E4N next to E4, and E0N (pool ratio)
d4n, d4, d0n = in_exp("E4N", S), in_exp("E4", S), in_exp("E0N", S)
if not d4n.empty:
    fig, ax = figure(3)
    for k, t in enumerate(sorted(d4n.threads.unique())):
        lines(ax[k], d4[d4.threads == t], "read_random_exp_range", "throughput_ops", faint=True)
        lines(ax[k], d4n[d4n.threads == t], "read_random_exp_range", "throughput_ops")
        ax[k].set_title(f"{t} thread{'s' if t > 1 else ''}, by skew (ops/s)")
        ax[k].set_xticks([0, 5, 10, 20], ["0", "5", "10", "20"])
        ax[k].set_xlim(-1.6, 21.2)
        ax[k].yaxis.set_major_formatter(NUM)
        ax[k].set_ylim(0, None)
        ax[k].set_xlabel("read_random_exp_range")
    grouped_bars(ax[2], d0n[d0n.read_random_exp_range == 10], "high_pri_pool_ratio", [0.0, 0.5, 1.0], "throughput_ops")
    ax[2].set_title("Skewed, 1 thread, by ratio (ops/s)")
    ax[2].yaxis.set_major_formatter(NUM)
    ax[2].set_xlim(-0.62, 2.48)
    ax[2].set_xticklabels(["0", "0.5", "1"])
    ax[2].set_xlabel("cache_high_pri_pool_ratio")
    save(fig, "e4n.png")

# ---------------------------------------------------------------- E1X: 64-128 MB at skew 10
d1x = in_exp("E1X", S)
if not d1x.empty:
    fig, ax = figure(3)
    ts = sorted(d1x.threads.unique())
    for k, t in enumerate(ts):
        lines(ax[k], d1x[d1x.threads == t], "cache_mb", "throughput_ops", dodge=0.9)
        ax[k].set_title(f"Throughput, {t} thread{'s' if t > 1 else ''} (ops/s)")
        ax[k].yaxis.set_major_formatter(NUM)
        ax[k].set_ylim(0, None)
    lines(ax[2], d1x[d1x.threads == ts[0]], "cache_mb", "index_miss_ratio", dodge=0.9)
    ax[2].set_title("Index-block miss ratio, 1 thread")
    ax[2].yaxis.set_major_formatter(PCT)
    ax[2].set_ylim(0, None)
    for a in ax:
        a.set_xticks([64, 80, 96, 128], ["64", "80", "96", "128 MB"])
        a.set_xlim(56, 136)
        a.set_xlabel("block cache size, skew 10")
    save(fig, "e1x.png")

# ---------------------------------------------------------------- E2M and E3M: 1M keys in a 1 GB cache
d2m, d3m = in_exp("E2M", SM), in_exp("E3M", SM)
if not d2m.empty:
    fig, ax = figure(2)
    fig.subplots_adjust(bottom=0.21)
    u = d2m[d2m.read_random_exp_range == 0]
    lines(ax[0], u, "threads", "throughput_ops")
    tmax = int(u.threads.max())
    ax[0].set_xticks(sorted(u.threads.unique()))
    ax[0].set_xlim(0.4, tmax + 0.6)
    ax[0].set_title("Threads, uniform (ops/s)")
    ax[0].yaxis.set_major_formatter(NUM)
    ax[0].set_ylim(0, None)
    ax[0].set_xlabel("reader threads")
    if tmax >= 8:  # the M4's 4 performance cores: threads 5-10 land on efficiency cores
        ax[0].axvline(4, color=AXIS, lw=1.4, zorder=1)
        ax[0].text(4.15, 0.04, "4 performance cores", transform=ax[0].get_xaxis_transform(), fontsize=16,
                   color=MUTED, ha="left", va="bottom")
    order = [(LRU, 0), (LRU, 2), (LRU, 4), (LRU, 6), (AUTO, 0), (AUTO, 2), (FIXED, 0), (FIXED, 2)]
    pos = [0, 1, 2, 3, 4.6, 5.6, 7.2, 8.2]
    dd = d3m[d3m.read_random_exp_range == 0]
    for p, (ct, bits) in zip(pos, order):
        r = dd[(dd.cache_type == ct) & (dd.shard_bits == bits)]
        if r.empty:
            continue
        r = r.iloc[0]
        m = r.throughput_ops_mean
        ax[1].bar(p, m, width=0.78, color=C[ct], zorder=2)
        ax[1].errorbar(p, m, yerr=whisker(r, "throughput_ops", m), color=INK2, elinewidth=1.6, capsize=0, zorder=3)
    ax[1].set_xticks(pos, ["1", "4", "16", "64", "1", "4", "1", "4"])
    for gx, label in [(1.5, "LRU"), (5.1, "HCC auto"), (7.7, "HCC fixed")]:
        ax[1].text(gx, -0.2, label, transform=ax[1].get_xaxis_transform(), ha="center", va="top",
                   fontsize=18, color=INK2)
    ax[1].set_title(f"Shards, {tmax} threads, uniform (ops/s)")
    ax[1].yaxis.set_major_formatter(NUM)
    ax[1].grid(axis="x", visible=False)
    save(fig, "e2m.png")

# lock wait on the small DB, for the slide text
if not SL.empty and "lock_wait_share_mean" in SL:
    lk = SL[SL.cache_type == LRU].sort_values(["read_random_exp_range", "shard_bits", "threads"])
    print(lk[["experiments", "shard_bits", "threads", "read_random_exp_range", "lock_wait_share_mean",
              "throughput_ops_mean"]].to_string(index=False))
