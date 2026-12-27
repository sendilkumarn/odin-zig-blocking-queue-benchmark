# Odin vs Zig vs Blood Blocking Queue Benchmark

Five stages of a multi-producer / single-consumer queue, implemented three
times — in Odin, in Zig, and in [Blood](https://blood-lang.org) — with the
versions kept as close to line-for-line equivalent as the languages allow.

The question the benchmarks ask is not really "which language is faster".
All three compile through LLVM with optimisations on, so on identical machine
code they land in the same place. The interesting part is what each language's
*standard library and defaults* cost you before you start hand-rolling
primitives, and how much of the remaining gap is the queue design rather than
the language.

Four producer threads send 250,000 `u64` items each to one consumer.
Each queue has 1,024 slots. Stages 01–03 share one queue, while stages
04–05 use four queues for a total of 4,096 slots.

- `pop()` takes one item per call.
- `drain()` takes up to 64 items per call.

## The stages

| Stage | What it tests |
|---|---|
| `01_mutex_queue` | Producers sleep on a condition variable when the shared queue fills up. |
| `02_mutex_variants` | Producers release the lock and retry when full. Compare the standard mutex and several spinlocks. |
| `03_lockfree_mpsc` | Producers compete for a shared counter. Compare 128-byte padded slots with 16-byte packed slots. |
| `04_spsc_fanin` | Each producer writes to its own queue. The consumer visits each in turn. Timing includes thread creation. |
| `05_spsc_fanin_barrier` | Same four queues, but the timer starts once all producers are ready. |

In stage 02, `std Mutex` means Odin's `sync.Mutex`, Zig's `std.Io.Mutex` or
Blood's `std.sync.Mutex`. All three implementations include a custom
`AtomicMutex` and `TicketMutex`. Odin also tests `sync.Atomic_Mutex` and
`sync.Ticket_Mutex`, labelled `std AtomicMutex` and `std TicketMutex`;
Blood ships only one mutex, so it has no counterpart to those two rows.

Stages 03–05 use a fixed **128-byte** layout in all three languages. That's the
cache-line size reported by `sysctl -n hw.cachelinesize` on the Apple M1
used here. One padded slot or eight packed slots fit in 128 bytes.
On other machines the same layout may span a different number of cache
lines. See the [earlier 64-byte experiment](results/alignment-fix.md).

## Running them

```sh
./runbench.py              # build everything, 10 runs each, averaged
./runbench.py -n 30        # 30 runs
./runbench.py --stage 04   # just one stage
./runbench.py --lang zig --lang blood       # only these languages
./runbench.py -n 20 -o results/RESULTS.md   # also write a markdown table
```

Each program also runs standalone. `./build/02_mutex_variants_odin --list`
prints its measurement keys, and passing one runs just that measurement:

```sh
./build/02_mutex_variants_odin ticket/drain
```

**Every measurement runs in its own process, and the order is shuffled each
repetition.** This removes measurement order as a question, and lets any single
measurement be re-run on its own. Measured, the position effect turns out to be
small — the same spinlock reads 3.57 M ops/s sitting fourth in a ten-measurement
process and 3.67 M ops/s isolated, a 2.7% difference over ten runs each — so
treat isolation as hygiene rather than a fix for a large known bias.

What *is* large is run-to-run variance: a single run of the spin-heavy variants
can land anywhere in a ±20% band. Use `-n 20` or more before drawing any
conclusion, and compare standard deviations, not just means.

The driver reports mean, median, standard deviation, min and max for each
measurement, and an Odin-vs-Zig ratio per stage.

Each producer sends 0 through 249,999. The driver stops on the first
checksum that differs from `4 × 250000 × 249999 / 2 = 124999500000`,
including during warmup. A matching sum cannot detect reordering or
errors that cancel each other out. Run the driver tests with
`python3 -B -m unittest test_runbench`.

Build flags, applied by the driver:

- Odin: `-o:speed -no-bounds-check`
- Zig: `-O ReleaseFast`
- Blood: none — `blood build` is a release build by default

That last line is not a like-for-like comparison. A Blood release build
**keeps its overflow and bounds checks**, and there is no flag to drop them, so
the Blood column pays for safety the other two switched off. See
[blood/README.md](blood/README.md) for that and the other places the Blood port
had to diverge.

## Requirements

- [Odin](https://odin-lang.org) — developed against `dev-2026-11`
- [Zig](https://ziglang.org) **0.16.0** — stage 01 and 02 use the `std.Io`
  mutex/condition API, which does not exist in 0.15 or earlier
- [Blood](https://blood-lang.org) **0.0.24** — installs to `~/.blood/bin`,
  which the driver finds even when it is not on `PATH`. Blood is pre-alpha with
  no backward compatibility before 1.0, so another version will likely need
  edits
- Python 3.9+ for the driver

Pass `--lang` to run without one of them installed.

## Reading the numbers

Compare runs on the same machine with the same set of benchmarks. The
five threads can run on a mix of performance and efficiency cores on
the M1. Check the spread across runs, especially for spinlocks.

See the [full results](results/RESULTS.md) and the
[illustrated write-up](blog/odin-vs-zig-mpsc-queues.md).

## Layout

```
odin/        five benchmark programs, one per stage
zig/         the same five, in Zig
blood/       the same five, in Blood, plus notes on where it had to diverge
runbench.py  build + run N times + average
results/     generated result tables
blog/        write-up
```
