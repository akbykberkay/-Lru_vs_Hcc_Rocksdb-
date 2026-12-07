### E5: scan resistance, 1 thread

| scan before measuring | cache MB | skew | cache | throughput (ops/s) | p50 (µs) | p99 (µs) | p99.9 (µs) | data miss | index miss | filter miss | CPU µs/op | cycles/op | reps |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| none | 512 | 10 | HyperClockCache (auto) | 19,820 ± 365 | 56.6 | 148.0 | 270.6 | 53.42% | 0.01% | 0.00% | 6.50 | 28,631 | 3 |
| none | 512 | 10 | HyperClockCache (fixed) | 19,587 ± 98 | 56.8 | 152.7 | 295.4 | 53.56% | 0.02% | 0.00% | 6.57 | 28,876 | 3 |
| none | 512 | 10 | LRUCache | 21,355 ± 122 | 5.7 | 148.0 | 246.3 | 48.73% | 0.00% | 0.00% | 6.55 | 28,980 | 3 |
| readseq of SCAN_READS keys | 512 | 10 | HyperClockCache (auto) | 18,982 ± 726 | 58.2 | 163.5 | 418.5 | 54.52% | 0.05% | 0.01% | 6.40 | 28,286 | 3 |
| readseq of SCAN_READS keys | 512 | 10 | HyperClockCache (fixed) | 19,389 ± 251 | 58.3 | 152.7 | 276.4 | 54.64% | 0.05% | 0.01% | 6.37 | 28,124 | 3 |
| readseq of SCAN_READS keys | 512 | 10 | LRUCache | 21,152 ± 123 | 6.7 | 154.6 | 249.6 | 48.85% | 0.00% | 0.00% | 6.35 | 28,355 | 3 |
| readtocache, whole DB | 512 | 10 | HyperClockCache (auto) | 18,675 ± 220 | 58.4 | 191.1 | 630.6 | 54.74% | 0.44% | 0.14% | 6.59 | 29,035 | 3 |
| readtocache, whole DB | 512 | 10 | HyperClockCache (fixed) | 18,626 ± 238 | 58.6 | 191.6 | 619.5 | 54.86% | 0.45% | 0.14% | 6.59 | 29,118 | 3 |
| readtocache, whole DB | 512 | 10 | LRUCache | 21,324 ± 268 | 6.3 | 149.9 | 240.8 | 48.87% | 0.00% | 0.00% | 6.59 | 28,863 | 3 |
