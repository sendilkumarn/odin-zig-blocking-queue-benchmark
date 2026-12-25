package mutex_queue

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:sync"
import "core:thread"
import "core:time"

CAPACITY :: 1024 // Must be a power of 2
PRODUCERS :: 4
ITEMS_PER_PRODUCER :: 250_000
TOTAL_ITEMS :: PRODUCERS * ITEMS_PER_PRODUCER
BATCH_SIZE :: 64

Blocking_Queue :: struct($T: typeid) {
	buffer:           []T,
	head:             int,
	tail:             int,
	count:            int,
	mask:             int,

	mutex:            sync.Mutex,
	not_full:         sync.Cond,
	not_full_waiters: int,

	allocator:        runtime.Allocator,
}

init :: proc(q: ^Blocking_Queue($T), capacity: int, allocator := context.allocator) -> runtime.Allocator_Error {
	assert(capacity > 0 && (capacity & (capacity - 1)) == 0, "capacity must be a power of 2")
	q.buffer = make([]T, capacity, allocator) or_return
	q.mask = capacity - 1
	q.allocator = allocator
	return nil
}

destroy :: proc(q: ^Blocking_Queue($T)) {
	delete(q.buffer, q.allocator)
	q.buffer = nil
}

push :: proc(q: ^Blocking_Queue($T), item: T) {
	sync.mutex_lock(&q.mutex)
	defer sync.mutex_unlock(&q.mutex)

	if q.count == len(q.buffer) {
		q.not_full_waiters += 1
		for q.count == len(q.buffer) {
			sync.cond_wait(&q.not_full, &q.mutex)
		}
		q.not_full_waiters -= 1
	}

	q.buffer[q.tail] = item
	q.tail = (q.tail + 1) & q.mask
	q.count += 1
}

pop :: proc(q: ^Blocking_Queue($T)) -> Maybe(T) {
	sync.mutex_lock(&q.mutex)
	defer sync.mutex_unlock(&q.mutex)

	if q.count == 0 do return nil

	item := q.buffer[q.head]
	q.head = (q.head + 1) & q.mask
	q.count -= 1

	if q.not_full_waiters > 0 {
		sync.cond_signal(&q.not_full)
	}
	return item
}


drain :: proc(q: ^Blocking_Queue($T), out: []T) -> int {
	sync.mutex_lock(&q.mutex)
	defer sync.mutex_unlock(&q.mutex)

	n := min(q.count, len(out))
	if n == 0 do return 0

	for i in 0 ..< n {
		out[i] = q.buffer[q.head]
		q.head = (q.head + 1) & q.mask
	}
	q.count -= n

	if q.not_full_waiters > 0 {
		sync.cond_broadcast(&q.not_full)
	}
	return n
}

producer :: proc(q: ^Blocking_Queue(u64)) {
	for i in 0 ..< u64(ITEMS_PER_PRODUCER) {
		push(q, i)
	}
}

run_pop_bench :: proc() {
	q: Blocking_Queue(u64)
	assert(init(&q, CAPACITY) == nil)
	defer destroy(&q)

	threads: [PRODUCERS]^thread.Thread
	start := time.tick_now()

	for i in 0 ..< PRODUCERS {
		threads[i] = thread.create_and_start_with_poly_data(&q, producer)
	}

	consumed: u64 = 0
	checksum: u64 = 0
	empty_polls: u64 = 0
	for consumed < TOTAL_ITEMS {
		if val, ok := pop(&q).?; ok {
			checksum += val
			consumed += 1
		} else {
			empty_polls += 1
			thread.yield()
		}
	}

	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}

	elapsed_ms := time.duration_milliseconds(time.tick_since(start))
	mops := f64(TOTAL_ITEMS) / (elapsed_ms * 1000.0)
	fmt.printfln("[Mutex Queue]  pop()   : %8.2f ms | %6.2f M ops/s | checksum=%d", elapsed_ms, mops, checksum)
	fmt.printfln("    diag: consumer found the queue empty %d times in %d pops", empty_polls, TOTAL_ITEMS)
}

run_drain_bench :: proc() {
	q: Blocking_Queue(u64)
	assert(init(&q, CAPACITY) == nil)
	defer destroy(&q)

	threads: [PRODUCERS]^thread.Thread
	start := time.tick_now()

	for i in 0 ..< PRODUCERS {
		threads[i] = thread.create_and_start_with_poly_data(&q, producer)
	}

	batch: [BATCH_SIZE]u64
	consumed: u64 = 0
	checksum: u64 = 0
	for consumed < TOTAL_ITEMS {
		n := drain(&q, batch[:])
		if n == 0 {
			thread.yield()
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

	elapsed_ms := time.duration_milliseconds(time.tick_since(start))
	mops := f64(TOTAL_ITEMS) / (elapsed_ms * 1000.0)
	fmt.printfln("[Mutex Queue]  drain() : %8.2f ms | %6.2f M ops/s | checksum=%d", elapsed_ms, mops, checksum)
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
	for m in MEASUREMENTS {
		run_measurement(m)
	}
}
