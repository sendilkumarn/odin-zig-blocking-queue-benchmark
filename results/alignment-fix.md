# Revisiting the 64-byte alignment experiment

The original Odin test compared 8-byte and 64-byte alignment while
keeping the queue size at 8,320 bytes. I treated a 64-byte boundary as
a cache-line boundary. The Apple M1 I used reports **128 bytes** for
`sysctl -n hw.cachelinesize`.

I measured offsets of 48 and 0 **modulo 64**. Those offsets don't tell
me where the queues started within a 128-byte line. Even with 64-byte
alignment, two cursors 64 bytes apart could share a line. I can't use
these timings to identify false sharing or cache-set conflicts.

Both implementations now use 128-byte alignment and spacing in stages
03–05. The [current results](RESULTS.md) use that layout. The historical
numbers below describe only the old experiment.

## Original measurements

Odin only, 20 runs per measurement, one process per measurement, order shuffled,
**identical harness and identical target subset — the attribute is the only
variable**:

| Stage | Variant | Op | Unaligned | Aligned | Change |
|---|---|---|---:|---:|---:|
| 03 | `[LF packed]` | `drain()` | 9.87 ± 0.40 | 9.89 ± 0.60 | +0.2% |
| 03 | `[LF packed]` | `pop()` | 10.37 ± 0.58 | 10.25 ± 0.64 | −1.2% |
| 03 | `[LF padded]` | `drain()` | 12.70 ± 0.61 | 12.37 ± 0.66 | −2.6% |
| 03 | `[LF padded]` | `pop()` | 12.58 ± 0.76 | 12.46 ± 0.68 | −1.0% |
| 04 | `[4x SPSC]` | `drain()` | 149.38 ± 11.48 | 146.15 ± 12.43 | −2.2% |
| 04 | `[4x SPSC]` | `pop()` | 18.81 ± 0.71 | 18.48 ± 1.02 | −1.8% |
| 05 | `[4x SPSC+gate]` | `drain()` | **103.08 ± 3.04** | **62.50 ± 3.30** | **−39.4%** |
| 05 | `[4x SPSC+gate]` | `pop()` | **18.95 ± 0.95** | **24.64 ± 1.94** | **+30.0%** |

In stages 03 and 04 the means shifted by less than 3%. In stage 05,
64-byte alignment coincided with 39% lower throughput for `drain()`
and 30% higher throughput for `pop()`. The reason remains open.

## Correction

An earlier version of this file reported the fix as **+62% on stage 05
`drain()`**. That number came from comparing a 32-measurement run against an
8-measurement run: the two had different thermal load and different
co-tenancy, so the comparison was invalid. Re-measured with the subset held
constant, the sign reverses. The lesson generalises to the rest of this repo —
only compare runs whose target set is identical.

## A second correction, on methodology

This repo also briefly claimed that *position within a process* was worth up to
3.5x, on the strength of one ad-hoc run reading 0.92 M ops/s against a 20-run
mean of 3.22. Measured properly — ten runs each way, interleaved, same binary:

| | mean | sd | min | max | range |
|---|---:|---:|---:|---:|---:|
| in-sequence (position 4 of 10) | 3.57 | 0.37 | 3.09 | 4.21 | 1.36x |
| isolated (own process) | 3.67 | 0.25 | 3.31 | 4.04 | 1.22x |

A 2.7% difference in the means. There is no meaningful position effect; the
0.92 reading was an outlier from a sample of one. The harness still isolates
and shuffles, because it is cheap and removes the question, but not because it
corrects a large measured bias.

The real hazard both corrections point at is the same one: **a single run of
these spin-heavy benchmarks lands anywhere in a ±20% band.** Two of the
findings originally written up here were single-run artifacts dressed in a
plausible hardware mechanism.
