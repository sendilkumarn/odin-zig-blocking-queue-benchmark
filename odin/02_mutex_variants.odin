package mutex_variants

import "base:intrinsics"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:sync"
import "core:thread"
import "core:time"

CAPACITY :: 1024 // Power of 2
MASK :: CAPACITY - 1
PRODUCERS :: 4
ITEMS_PER_PRODUCER :: 250_000
TOTAL_ITEMS :: PRODUCERS * ITEMS_PER_PRODUCER
BATCH_SIZE :: 64

// Exact match to Zig's AtomicMutex
Custom_Atomic_Mutex :: struct {
	locked: bool,
}

custom_atomic_lock :: proc(m: ^Custom_Atomic_Mutex) {
	for intrinsics.atomic_exchange_explicit(&m.locked, true, .Acquire) {
		for intrinsics.atomic_load_explicit(&m.locked, .Relaxed) {
			intrinsics.cpu_relax()
		}
	}
}

custom_atomic_unlock :: proc(m: ^Custom_Atomic_Mutex) {
	intrinsics.atomic_store_explicit(&m.locked, false, .Release)
}

// Exact match to Zig's TicketMutex
Custom_Ticket_Mutex :: struct {
	next:    uint,
	serving: uint,
}

custom_ticket_lock :: proc(m: ^Custom_Ticket_Mutex) {
	ticket := intrinsics.atomic_add_explicit(&m.next, 1, .Relaxed)
	for intrinsics.atomic_load_explicit(&m.serving, .Acquire) != ticket {
		intrinsics.cpu_relax()
	}
}

custom_ticket_unlock :: proc(m: ^Custom_Ticket_Mutex) {
	next_serving := intrinsics.atomic_load_explicit(&m.serving, .Relaxed) + 1
	intrinsics.atomic_store_explicit(&m.serving, next_serving, .Release)
}

// Generic lock helpers
lock_acquire :: proc(m: ^$M) {
	when M == sync.Mutex {
		sync.mutex_lock(m)
	} else when M == sync.Atomic_Mutex {
		sync.atomic_mutex_lock(m)
	} else when M == sync.Ticket_Mutex {
		sync.ticket_mutex_lock(m)
	} else when M == Custom_Atomic_Mutex {
		custom_atomic_lock(m)
	} else when M == Custom_Ticket_Mutex {
		custom_ticket_lock(m)
	}
}

lock_release :: proc(m: ^$M) {
	when M == sync.Mutex {
		sync.mutex_unlock(m)
	} else when M == sync.Atomic_Mutex {
		sync.atomic_mutex_unlock(m)
	} else when M == sync.Ticket_Mutex {
		sync.ticket_mutex_unlock(m)
	} else when M == Custom_Atomic_Mutex {
		custom_atomic_unlock(m)
	} else when M == Custom_Ticket_Mutex {
		custom_ticket_unlock(m)
	}
}

Ring_Queue :: struct($T: typeid, $M: typeid) {
	buffer: [CAPACITY]T,
	head:   int,
	tail:   int,
	count:  int,
	mutex:  M,
}

push :: proc(q: ^Ring_Queue($T, $M), item: T) {
	for {
		lock_acquire(&q.mutex)
		if q.count < CAPACITY {
			q.buffer[q.tail] = item
			q.tail = (q.tail + 1) & MASK
			q.count += 1
			lock_release(&q.mutex)
			return
		}
		lock_release(&q.mutex)
		intrinsics.cpu_relax()
	}
}

pop :: proc(q: ^Ring_Queue($T, $M)) -> (item: T, ok: bool) {
	lock_acquire(&q.mutex)
	if q.count == 0 {
		lock_release(&q.mutex)
		return {}, false
	}
	item = q.buffer[q.head]
	q.head = (q.head + 1) & MASK
	q.count -= 1
	lock_release(&q.mutex)
	return item, true
}

drain :: proc(q: ^Ring_Queue($T, $M), out: []T) -> int {
	lock_acquire(&q.mutex)
	n := min(q.count, len(out))
	for i in 0 ..< n {
		out[i] = q.buffer[q.head]
		q.head = (q.head + 1) & MASK
	}
	q.count -= n
	lock_release(&q.mutex)
	return n
}

producer :: proc(q: ^Ring_Queue(u64, $M)) {
	for i in 0 ..< u64(ITEMS_PER_PRODUCER) {
		push(q, i)
	}
}

bench_pop :: proc($M: typeid, label: string) {
	q: Ring_Queue(u64, M)
	threads: [PRODUCERS]^thread.Thread
	start := time.tick_now()

	for i in 0 ..< PRODUCERS {
		threads[i] = thread.create_and_start_with_poly_data(&q, producer)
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

bench_drain :: proc($M: typeid, label: string) {
	q: Ring_Queue(u64, M)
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

MEASUREMENTS :: []string {
	"std-mutex/pop",
	"std-atomic/pop",
	"std-ticket/pop",
	"atomic/pop",
	"ticket/pop",
	"std-mutex/drain",
	"std-atomic/drain",
	"std-ticket/drain",
	"atomic/drain",
	"ticket/drain",
}

run_measurement :: proc(key: string) -> bool {
	switch key {
	case "std-mutex/pop":
		bench_pop(sync.Mutex, "std Mutex")
	case "std-atomic/pop":
		bench_pop(sync.Atomic_Mutex, "std AtomicMutex")
	case "std-ticket/pop":
		bench_pop(sync.Ticket_Mutex, "std TicketMutex")
	case "atomic/pop":
		bench_pop(Custom_Atomic_Mutex, "AtomicMutex")
	case "ticket/pop":
		bench_pop(Custom_Ticket_Mutex, "TicketMutex")
	case "std-mutex/drain":
		bench_drain(sync.Mutex, "std Mutex")
	case "std-atomic/drain":
		bench_drain(sync.Atomic_Mutex, "std AtomicMutex")
	case "std-ticket/drain":
		bench_drain(sync.Ticket_Mutex, "std TicketMutex")
	case "atomic/drain":
		bench_drain(Custom_Atomic_Mutex, "AtomicMutex")
	case "ticket/drain":
		bench_drain(Custom_Ticket_Mutex, "TicketMutex")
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
	fmt.println("=== Odin Mutex Comparison (4 producers -> 1 consumer, 1M u64, cap=1024) ===")
	for m in MEASUREMENTS {
		run_measurement(m)
	}
}
