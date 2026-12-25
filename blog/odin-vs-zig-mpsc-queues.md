# Odin vs Zig: How fast can you empty a queue?

While looking at the [blocking queue implementation in Ghostty](https://github.com/ghostty-org/ghostty/blob/main/src/datastruct/blocking_queue.zig),
I started wondering how fast I could move a million items through a queue
in Zig and Odin.

So I built one in each language.

Zig was faster when reading one item at a time. But when I switched to
reading in batches, Odin took the lead.

## Why was Odin taking so long on single reads?

Reading one item at a time took Zig 77 milliseconds and Odin 195.
In batches, Odin finished in 34 milliseconds and Zig took 48.

I had four threads putting 250,000 numbers each into a single queue and
one thread taking them out. That's what I mean by a multi-producer,
single-consumer (MPSC) queue.

I started with a blocking queue. Everyone needs the same lock to get at
the numbers. If the queue fills up, the producer lets go of the lock and
goes to sleep. Watch what happens to item 5 when the consumer takes item 1.

![A producer waits with item 5 until the consumer takes item 1 and signals that space is available.](images/blocking-queue.svg)

I've drawn four slots here. The real queue has 1,024 and wraps around to
reuse them, so nothing actually slides along in memory.

My first guess was that the consumer kept finding the queue empty. It
yields the CPU when that happens, and I wondered how much time that was
costing me. So I added a counter.

In that earlier test, the Odin consumer found the queue empty just
**112 times** in a million successful reads. Zig, the faster one, found it empty 300 times.

There was one thing the consumer did at least a million times, though.
It took the lock.

![Reading four items takes four turns with the lock using pop() and one using drain().](images/batching.svg)

With `pop()`, I had to give the lock back after every item, even if there
were another 1,023 sitting right there. With `drain()`, I could take up
to 64 before letting go.

Here's the same result in millions of items per second. I ran each test
20 times on my Apple M1 and took the average.

| Language | One at a time | Up to 64 at a time |
|---|---:|---:|
| Odin | 5.14 | 29.51 |
| Zig | 13.07 | 21.03 |

That one change got me 5.7× the throughput in Odin and 1.6× in Zig.

## What if the producers kept trying?

Putting a thread to sleep and waking it up takes time. If the consumer's
about to make room anyway, why bother?

I tried letting the producer drop the lock and immediately try again.
I kept the standard mutex in each language. With batched reads, Odin
went from 29.51 million items per second to 10.12. Zig went from 21.03
to 17.78. I'd have been better off letting them sleep.

Watch where the orange dots bunch up as I change the queue.

![Four producers sleep or retry when a shared queue fills, compete for a shared counter, or write to separate queues.](images/queue-designs.svg)

Even when I got rid of the lock, all four producers still had to agree
on who got the next slot. They did that by updating one shared counter.

I tried 16-byte slots and 128-byte slots. Here's how the 128-byte version
did, in millions of items per second.

| Language | One at a time | Up to 64 at a time |
|---|---:|---:|
| Odin | 14.27 | 14.28 |
| Zig | 8.64 | 8.37 |

In Odin, batching took me from 14.27 to 14.28. I could read 64 items
at a time and the producers still had to claim those slots one by one.

## Did I even need one queue?

For this benchmark, I was just adding up the numbers. I didn't care
whether I got a number from the first producer before or after one from
the third.

That gave me a way to get rid of the shared counter. I gave each producer
its own queue and had the consumer go around the four queues in turn.

![Four producers take turns claiming slots in a shared queue. With private queues, all four can write at once.](images/slot-claims.svg)

With batched reads, **Odin hit 127 million items per second and Zig hit
108 million**. That's about 9× and 13× what I got with the shared counter.

Say one producer sends A and then B. You'll still get A before B. But if another producer sent C
in between, you might read A, B, C. I also had four times as much room
now, since each queue had its own 1,024 slots.

## What if everyone starts together?

The whole test took about eight milliseconds in Odin, and I'd started
the clock before I'd even created the threads. I figured I could shave
a bit off that time by getting all four producers ready first.
Then I'd start the timer and let them go.

![The staggered test starts timing before thread creation. The second test starts timing once all four producers are ready.](images/start-times.svg)

With a common start signal, Odin went from 127 million items per second
to **79 million**. Zig went from 108 million to **114 million**.

I'd changed two things at once. I'd taken thread creation out of the
timing, and I'd taken away the first producer's head start. In the
original test, the consumer could already be reading from the first
queue while I was still creating the fourth thread.

![Average batch throughput in millions of items per second, Odin and Zig respectively. Blocking 29.51 and 21.03, retrying 10.12 and 17.78, shared counter 14.28 and 8.37, private staggered 127.27 and 107.76, private with a common signal 79.00 and 114.44.](images/throughput.svg)

If all four producers tend to get busy at once, I'd pay more attention
to that last pair of bars. I'd also look at the spread. Zig averaged
114 million, but individual runs ranged from 71 to 129 million. I'd be
careful about reading much into that small increase in Zig.

## A few things I had to take back

At one point I'd written a whole explanation of why a ticket lock was
so fast. It hands out the lock in arrival order, so I figured the
consumer was guaranteed a turn every fifth time. I'd based the whole thing
on one run.

Over 20 runs, the ticket lock came last on `pop()` in both languages.

I also blamed one especially slow run on where the test sat in a
sequence. I ran it on its own and as part of the sequence ten times
each. The averages were only 2.7% apart.

I also got [memory alignment](../results/alignment-fix.md) wrong.
I thought aligning Odin's queues to 64 bytes had made batched reads 62%
faster. Then I noticed I'd run 32 benchmarks before the change and only
eight after it. When I repeated the same set both ways with a common
start signal, `drain()` got 39% slower and `pop()` got 30% faster.

I'd also assumed a cache line was 64 bytes. My M1 reports 128. The
older experiment tells me what happened with 64-byte alignment, but
it can't tell me why. I reran the benchmarks for this post with the
shared counter and private queues aligned to 128 bytes.

If I were doing this again, I'd start by asking whether A, B, C was an
acceptable result when the messages arrived A, C, B. For my checksum,
sure. For a log that needs to preserve arrival order, I'd keep the
shared queue and try batching the reads first.

---

I ran each measurement in a fresh process, shuffled the order each round
and checked the sum every time. The animations illustrate the steps.
The [full results](../results/RESULTS.md) show throughput and how much
it varied on one machine. I didn't measure how long individual items
waited in the queue.

To run it yourself, use `./runbench.py -n 20`.
