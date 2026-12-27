# The Blood port

The same five stages as `odin/` and `zig/`, in [Blood](https://blood-lang.org)
0.0.24. Blood is a safe systems language with no `unsafe`: forked tasks reach
shared state only through `Mutex` or `Atomic`, and there are no raw pointers.
That makes some of the Odin and Zig code untranslatable line for line, so this
file records every place the port had to diverge, and why.

Built and run by the same driver:

```sh
./runbench.py --lang blood
./build/03_lockfree_mpsc_blood padded/pop
```

## What carried over unchanged

The workload is identical: four producers send 0..249,999 each to one
consumer, 1,024 slots per queue, `pop()` one at a time and `drain()` up to 64.
Every stage prints the same line format and is checked against the same
`124999500000` checksum.

The layout carried over exactly. `std.sync.CachePadded<T>` is `@align(128)`,
and 128 bytes is also the `LINE_BYTES` the Odin and Zig versions hard-code for
the M1. Measured with `std.mem.size_of`, a padded cell is **128 bytes** and a
packed cell is **16** — the same two layouts stage 03 compares. Two slots 128
bytes apart always land on different 128-byte lines, so the padded variant
cannot false-share between neighbours whatever the buffer's base address.

## Where the port diverges

### 1. No condition variable (stage 01)

Blood has no `cond_wait`/`cond_signal`. The closest primitive, `WaitFlag`, has
no race-free "release this lock and sleep" step, so a retry loop around it
would have a lost-wakeup window.

Stage 01 therefore blocks producers on a counting `Semaphore` holding one
permit per free slot: `acquire` parks a producer when the ring is full and
`release` wakes one when the consumer frees a slot. That is the same
behaviour `cond_wait` gives, through the primitive Blood actually provides.

### 2. `Mutex<T>` owns its payload (stage 02)

`std.sync.Mutex<T>` has no `lock`/`unlock` pair — the payload is reachable only
inside `m.with { mut v => ... }`, and re-entry traps. So Blood's own mutex
cannot implement the `acquire`/`release` `Lock` trait the two spinlocks share,
and the `std Mutex` variant gets its own benchmark bodies built on `with`.

Blood also ships exactly one mutex, so there is no equivalent of Odin's
`std AtomicMutex` and `std TicketMutex` rows. Stage 02 runs three variants
(`std Mutex`, `AtomicMutex`, `TicketMutex`) against Zig's three.

### 3. Shared state must be `Atomic` (stages 02–05)

A ring guarded by a hand-rolled spinlock, or by nothing at all, still has to be
reachable from four forked tasks. Blood allows that only through `Mutex` or
`Atomic`, so those rings store their slots and cursors as `Atomic<u64>` and use
`.Relaxed` inside the critical section, where Odin and Zig use plain fields.
On arm64 a relaxed atomic load and store lower to the same `ldr`/`str`, so this
is a type-system difference rather than a code-generation one.

The same applies to `head_cache` and `tail_cache` in stages 04 and 05, which
each belong to one side only and are plain fields in the other two languages.

### 4. No spin hint — and it matters a lot

Blood 0.0.24 exposes no `cpu_relax`/`pause`/`yield` intrinsic (none of its 117
intrinsics is one), so every spin loop here is a bare retry loop where Odin and
Zig call `intrinsics.cpu_relax()`.

This is the single largest source of difference in the results, and it does not
cost all variants equally:

- **`AtomicMutex` collapses.** An unfair test-and-set lock plus four producers
  that find the ring full, release, and immediately re-win the lock starves the
  consumer. Five measured runs of `atomic/pop` ranged from **2.2 s to 22 s** —
  a 10x spread against roughly 1.1 s for Odin. Treat that row as a
  demonstration of the missing hint, not as a throughput number.
- **`TicketMutex` does fine.** Being fair, it cannot starve the consumer, and
  without cycles spent in `cpu_relax` it comes out *ahead* of both Odin and Zig.

### 5. Checks stay on in release builds

`blood build` is a release build by default and **keeps overflow and bounds
checks**, with no flag to drop them. The rival builds switch theirs off:
Odin runs `-o:speed -no-bounds-check` and Zig `-O ReleaseFast`.

Every `& MASK` index in this port is provably in range, but Blood cannot prove
it, so the bounds check remains. Blood's numbers include safety the other two
columns paid nothing for — which is itself one of the things the benchmark set
out to measure.

### 6. Structured concurrency instead of raw threads

There is no `thread.create`/`join`. Producers are `fork { ... }` inside a
`scope { ... }`, which joins on exit, under `provide { std.tasks.PoolTasks }`
(real OS threads; `BLOOD_THREADS` sets the width). Timing still spans thread
creation, as in the other two versions.

Stage 05 keeps the hand-rolled `ready` counter and `go` gate rather than
`std.sync.Barrier`: a barrier releases all five tasks at once, which would let
producers start before the consumer takes the start timestamp.

### 7. No OS-thread yield

Stage 01's consumer calls `thread.yield()` in Odin and Zig when it finds the
queue empty. Blood's only yield is for fibers, so the consumer spins. With
four producers and one consumer on eight cores nothing is oversubscribed, so
this mostly affects how politely the benchmark shares the machine.

## Two checker notes

Worth knowing before editing these files:

- **Projecting a non-`Copy` field out of a `view` is refused** by the lowerer
  (`unsupported ownership`). A bare parameter is already a borrow in Blood, and
  `view` is the weaker form — so these files take `q: SpinRing`, not
  `q: view SpinRing`. For the same reason stage 03's `Cells` trait returns
  plain `u64` values instead of a `view Cell`.
- **`Vec<T>` indexing copies; slice indexing borrows.** `v[i]` on a
  `Vec<Atomic<u64>>` tries to copy the atomic out and is refused. Take
  `v.view_of()` first and index the `[T]` slice.

## Files

```
package.blood              name = "bq"
bench.blood                shared result-line formatting
01_mutex_queue.blood       Mutex + Semaphore, producers block when full
02_mutex_variants.blood    std Mutex, AtomicMutex, TicketMutex; producers retry
03_lockfree_mpsc.blood     bounded Vyukov MPSC, padded and packed cells
04_spsc_fanin.blood        four SPSC rings, one per producer
05_spsc_fanin_barrier.blood  the same four, with a start gate
```

Entry points are `bq.<namespace>.main`, so the driver builds stage 03 with
`blood build bq.lockfree_mpsc.main -o build/03_lockfree_mpsc_blood`.
