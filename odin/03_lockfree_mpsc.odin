package lockfree_mpsc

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

// Compare padded and packed cells with the same shared cursor.
Cell :: struct($T: typeid, $PAD: int) {
	seq:  uint,
	data: T,
	_pad: [PAD]u8,
}

PADDED :: LINE_BYTES - size_of(uint) - size_of(u64)
PACKED :: 0

MPSC_Queue :: struct($T: typeid, $PAD: int) #align (LINE_BYTES) {
	buffer:      [CAPACITY]Cell(T, PAD),
	_pad0:       [LINE_BYTES]u8,
	enqueue_pos: uint,
	_pad1:       [LINE_BYTES - size_of(uint)]u8,
	dequeue_pos: uint,
	_pad2:       [LINE_BYTES - size_of(uint)]u8,
}

init :: proc(q: ^MPSC_Queue($T, $PAD)) {
	for i in 0 ..< CAPACITY {
		q.buffer[i].seq = uint(i)
	}
	q.enqueue_pos = 0
	q.dequeue_pos = 0
}

push :: proc(q: ^MPSC_Queue($T, $PAD), item: T) {
	cell: ^Cell(T, PAD)
	pos := intrinsics.atomic_load_explicit(&q.enqueue_pos, .Relaxed)

	for {
		cell = &q.buffer[pos & MASK]
		seq := intrinsics.atomic_load_explicit(&cell.seq, .Acquire)
		diff := int(seq) - int(pos)

		if diff == 0 {
			old_pos, ok := intrinsics.atomic_compare_exchange_weak_explicit(
				&q.enqueue_pos,
				pos,
				pos + 1,
				.Relaxed,
				.Relaxed,
			)
			if ok {
				break
			}
			pos = old_pos
		} else if diff < 0 {
			// Queue is full; back off briefly and retry
			intrinsics.cpu_relax()
			pos = intrinsics.atomic_load_explicit(&q.enqueue_pos, .Relaxed)
		} else {
			// Another producer claimed this slot first
			pos = intrinsics.atomic_load_explicit(&q.enqueue_pos, .Relaxed)
		}
	}

	cell.data = item
	intrinsics.atomic_store_explicit(&cell.seq, pos + 1, .Release)
}

pop :: proc(q: ^MPSC_Queue($T, $PAD)) -> (item: T, ok: bool) {
	pos := q.dequeue_pos
	cell := &q.buffer[pos & MASK]
	seq := intrinsics.atomic_load_explicit(&cell.seq, .Acquire)
	diff := int(seq) - int(pos + 1)

	if diff < 0 {
		return {}, false
	}

	item = cell.data
	intrinsics.atomic_store_explicit(&cell.seq, pos + CAPACITY, .Release)
	q.dequeue_pos = pos + 1
	return item, true
}

drain :: proc(q: ^MPSC_Queue($T, $PAD), out: []T) -> int {
	n := 0
	pos := q.dequeue_pos

	for n < len(out) {
		cell := &q.buffer[pos & MASK]
		seq := intrinsics.atomic_load_explicit(&cell.seq, .Acquire)
		if int(seq) - int(pos + 1) < 0 {
			break
		}
		out[n] = cell.data
		intrinsics.atomic_store_explicit(&cell.seq, pos + CAPACITY, .Release)
		pos += 1
		n += 1
	}

	q.dequeue_pos = pos
	return n
}

producer_padded :: proc(q: ^MPSC_Queue(u64, PADDED)) {
	for i in 0 ..< u64(ITEMS_PER_PRODUCER) {
		push(q, i)
	}
}

producer_packed :: proc(q: ^MPSC_Queue(u64, PACKED)) {
	for i in 0 ..< u64(ITEMS_PER_PRODUCER) {
		push(q, i)
	}
}

run_pop_bench :: proc($PAD: int, producer_proc: proc(_: ^MPSC_Queue(u64, PAD)), label: string) {
	q: MPSC_Queue(u64, PAD)
	init(&q)

	threads: [PRODUCERS]^thread.Thread
	start := time.tick_now()

	for i in 0 ..< PRODUCERS {
		threads[i] = thread.create_and_start_with_poly_data(&q, producer_proc)
	}

	consumed: u64 = 0
	checksum: u64 = 0
	for consumed < TOTAL_ITEMS {
		if val, ok := pop(&q); ok {
			checksum += val
			consumed += 1
		} else {
			intrinsics.cpu_relax()
		}
	}

	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}

	ms := time.duration_milliseconds(time.tick_since(start))
	mops := f64(TOTAL_ITEMS) / (ms * 1000.0)
	fmt.printfln("%-14s pop()   : %8.2f ms | %6.2f M ops/s | checksum=%d", label, ms, mops, checksum)
}

run_drain_bench :: proc($PAD: int, producer_proc: proc(_: ^MPSC_Queue(u64, PAD)), label: string) {
	q: MPSC_Queue(u64, PAD)
	init(&q)

	threads: [PRODUCERS]^thread.Thread
	start := time.tick_now()

	for i in 0 ..< PRODUCERS {
		threads[i] = thread.create_and_start_with_poly_data(&q, producer_proc)
	}

	batch: [BATCH_SIZE]u64
	consumed: u64 = 0
	checksum: u64 = 0
	for consumed < TOTAL_ITEMS {
		n := drain(&q, batch[:])
		if n == 0 {
			intrinsics.cpu_relax()
			continue
		}
		for item in batch[:n] {
			checksum += item
		}
		consumed += u64(n)
	}

	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}

	ms := time.duration_milliseconds(time.tick_since(start))
	mops := f64(TOTAL_ITEMS) / (ms * 1000.0)
	fmt.printfln("%-14s drain() : %8.2f ms | %6.2f M ops/s | checksum=%d", label, ms, mops, checksum)
}

MEASUREMENTS :: []string{"padded/pop", "padded/drain", "packed/pop", "packed/drain"}

run_measurement :: proc(key: string) -> bool {
	switch key {
	case "padded/pop":
		run_pop_bench(PADDED, producer_padded, "[LF padded]")
	case "padded/drain":
		run_drain_bench(PADDED, producer_padded, "[LF padded]")
	case "packed/pop":
		run_pop_bench(PACKED, producer_packed, "[LF packed]")
	case "packed/drain":
		run_drain_bench(PACKED, producer_packed, "[LF packed]")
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

	fmt.println("=== Odin Lock-Free MPSC (4 producers -> 1 consumer, 1M u64, cap=1024) ===")
	fmt.printfln("    sizeof(Cell) padded=%d packed=%d", size_of(Cell(u64, PADDED)), size_of(Cell(u64, PACKED)))
	for m in MEASUREMENTS {
		run_measurement(m)
	}
}
