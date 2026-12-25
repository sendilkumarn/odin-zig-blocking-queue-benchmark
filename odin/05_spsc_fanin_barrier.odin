package spsc_fanin_barrier

import "base:intrinsics"
import "core:fmt"
import "core:os"
import "core:thread"
import "core:time"

LINE_BYTES :: 128 // Fixed layout for the Apple M1 benchmark.
CAPACITY :: 1024 // Must be a power of 2
MASK :: CAPACITY - 1
PRODUCERS :: 4
ITEMS_PER_PRODUCER :: 250_000
TOTAL_ITEMS :: PRODUCERS * ITEMS_PER_PRODUCER
BATCH_SIZE :: 64

// Align each queue in the array as well as separating its cursors.
SPSC_Queue :: struct($T: typeid) #align (LINE_BYTES) {
	tail:       uint,
	head_cache: uint,
	_pad1:      [LINE_BYTES - 2 * size_of(uint)]u8,

	head:       uint,
	tail_cache: uint,
	_pad2:      [LINE_BYTES - 2 * size_of(uint)]u8,

	buffer:     [CAPACITY]T,
}

spsc_push :: proc(q: ^SPSC_Queue($T), item: T) {
	tail := q.tail
	for tail - q.head_cache >= CAPACITY {
		q.head_cache = intrinsics.atomic_load_explicit(&q.head, .Acquire)
		if tail - q.head_cache >= CAPACITY {
			intrinsics.cpu_relax()
		}
	}
	q.buffer[tail & MASK] = item
	intrinsics.atomic_store_explicit(&q.tail, tail + 1, .Release)
}

spsc_pop :: proc(q: ^SPSC_Queue($T)) -> (item: T, ok: bool) {
	head := q.head
	if head == q.tail_cache {
		q.tail_cache = intrinsics.atomic_load_explicit(&q.tail, .Acquire)
		if head == q.tail_cache {
			return {}, false
		}
	}
	item = q.buffer[head & MASK]
	intrinsics.atomic_store_explicit(&q.head, head + 1, .Release)
	return item, true
}

spsc_drain :: proc(q: ^SPSC_Queue($T), out: []T) -> int {
	head := q.head
	avail := q.tail_cache - head
	if avail == 0 {
		q.tail_cache = intrinsics.atomic_load_explicit(&q.tail, .Acquire)
		avail = q.tail_cache - head
		if avail == 0 {
			return 0
		}
	}

	n := int(min(avail, uint(len(out))))
	for i in 0 ..< n {
		out[i] = q.buffer[(head + uint(i)) & MASK]
	}

	intrinsics.atomic_store_explicit(&q.head, head + uint(n), .Release)
	return n
}

Producer_Args :: struct {
	q:     ^SPSC_Queue(u64),
	ready: ^int,
	go:    ^bool,
}

producer :: proc(args: ^Producer_Args) {
	// Signal main thread that this producer is spawned and ready
	intrinsics.atomic_add_explicit(args.ready, 1, .Release)

	// Spin until the consumer flips the start gate
	for !intrinsics.atomic_load_explicit(args.go, .Acquire) {
		intrinsics.cpu_relax()
	}

	for i in 0 ..< u64(ITEMS_PER_PRODUCER) {
		spsc_push(args.q, i)
	}
}

run_pop_bench :: proc() {
	queues: [PRODUCERS]SPSC_Queue(u64)
	args: [PRODUCERS]Producer_Args
	threads: [PRODUCERS]^thread.Thread
	ready: int = 0
	go: bool = false

	for i in 0 ..< PRODUCERS {
		args[i] = Producer_Args{&queues[i], &ready, &go}
		threads[i] = thread.create_and_start_with_poly_data(&args[i], producer)
	}

	// Wait for all producers to reach the starting line
	for intrinsics.atomic_load_explicit(&ready, .Acquire) < PRODUCERS {
		intrinsics.cpu_relax()
	}

	start := time.tick_now()
	intrinsics.atomic_store_explicit(&go, true, .Release)

	consumed: u64 = 0
	checksum: u64 = 0
	for consumed < TOTAL_ITEMS {
		got_any := false
		for i in 0 ..< PRODUCERS {
			if val, ok := spsc_pop(&queues[i]); ok {
				checksum += val
				consumed += 1
				got_any = true
			}
		}
		if !got_any {
			intrinsics.cpu_relax()
		}
	}

	elapsed := time.tick_since(start)

	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}

	ms := time.duration_milliseconds(elapsed)
	mops := f64(TOTAL_ITEMS) / (ms * 1000.0)
	fmt.printfln("[4x SPSC+gate] pop()   : %8.2f ms | %6.2f M ops/s | checksum=%d", ms, mops, checksum)
}

run_drain_bench :: proc() {
	queues: [PRODUCERS]SPSC_Queue(u64)
	args: [PRODUCERS]Producer_Args
	threads: [PRODUCERS]^thread.Thread
	ready: int = 0
	go: bool = false

	for i in 0 ..< PRODUCERS {
		args[i] = Producer_Args{&queues[i], &ready, &go}
		threads[i] = thread.create_and_start_with_poly_data(&args[i], producer)
	}

	for intrinsics.atomic_load_explicit(&ready, .Acquire) < PRODUCERS {
		intrinsics.cpu_relax()
	}

	batch: [BATCH_SIZE]u64
	consumed: u64 = 0
	checksum: u64 = 0

	start := time.tick_now()
	intrinsics.atomic_store_explicit(&go, true, .Release)

	for consumed < TOTAL_ITEMS {
		got_any := false
		for i in 0 ..< PRODUCERS {
			n := spsc_drain(&queues[i], batch[:])
			if n > 0 {
				for item in batch[:n] {
					checksum += item
				}
				consumed += u64(n)
				got_any = true
			}
		}
		if !got_any {
			intrinsics.cpu_relax()
		}
	}

	elapsed := time.tick_since(start)

	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}

	ms := time.duration_milliseconds(elapsed)
	mops := f64(TOTAL_ITEMS) / (ms * 1000.0)
	fmt.printfln("[4x SPSC+gate] drain() : %8.2f ms | %6.2f M ops/s | checksum=%d", ms, mops, checksum)
}

MEASUREMENTS :: []string{"pop", "drain"}

run_measurement :: proc(key: string) -> bool {
	switch key {
	case "pop":
		run_pop_bench()
	case "drain":
		run_drain_bench()
	case:
		return false
	}
	return true
}

main :: proc() {
	if len(os.args) > 1 {
		if os.args[1] == "--list" {
			for m in MEASUREMENTS {
				fmt.println(m)
			}
			return
		}
		if !run_measurement(os.args[1]) {
			fmt.eprintfln("unknown measurement: %s", os.args[1])
			os.exit(2)
		}
		return
	}
	fmt.println("=== Odin 4x SPSC with Start Barrier (4P -> 1C, 1M u64, cap=1024 each) ===")
	for m in MEASUREMENTS {
		run_measurement(m)
	}
}
