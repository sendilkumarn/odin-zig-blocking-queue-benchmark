//! Stage 2: how much of the mutex-queue cost is the mutex itself?
//!
//! The same ring buffer is instantiated three times over three different
//! locks: the standard library's futex-backed `std.Io.Mutex`, a naive
//! test-and-test-and-set spinlock, and a ticket (FIFO) spinlock.
//!
//! Mirrors odin/02_mutex_variants.odin.

const std = @import("std");

const CAPACITY = 1024; // Must be a power of 2
const MASK: usize = CAPACITY - 1;
const PRODUCERS = 4;
const ITEMS_PER_PRODUCER = 250_000;
const TOTAL_ITEMS = PRODUCERS * ITEMS_PER_PRODUCER;
const BATCH_SIZE = 64;

/// The standard library mutex: parks contending threads on a futex.
pub const LibMutex = struct {
    inner: std.Io.Mutex = .init,

    pub fn lock(m: *LibMutex, io: std.Io) void {
        m.inner.lockUncancelable(io);
    }
    pub fn unlock(m: *LibMutex, io: std.Io) void {
        m.inner.unlock(io);
    }
};

/// Test-and-test-and-set spinlock. No fairness, no parking.
pub const AtomicMutex = struct {
    locked: std.atomic.Value(bool) = .init(false),

    pub fn lock(m: *AtomicMutex, io: std.Io) void {
        _ = io;
        while (m.locked.swap(true, .acquire)) {
            while (m.locked.load(.monotonic)) {
                std.atomic.spinLoopHint();
            }
        }
    }
    pub fn unlock(m: *AtomicMutex, io: std.Io) void {
        _ = io;
        m.locked.store(false, .release);
    }
};

/// Ticket spinlock: hands the lock out in arrival order.
pub const TicketMutex = struct {
    next: std.atomic.Value(usize) = .init(0),
    serving: std.atomic.Value(usize) = .init(0),

    pub fn lock(m: *TicketMutex, io: std.Io) void {
        _ = io;
        const ticket = m.next.fetchAdd(1, .monotonic);
        while (m.serving.load(.acquire) != ticket) {
            std.atomic.spinLoopHint();
        }
    }
    pub fn unlock(m: *TicketMutex, io: std.Io) void {
        _ = io;
        const next_serving = m.serving.load(.monotonic) +% 1;
        m.serving.store(next_serving, .release);
    }
};

pub fn RingQueue(comptime T: type, comptime M: type) type {
    return struct {
        const Self = @This();

        buffer: [CAPACITY]T = undefined,
        head: usize = 0,
        tail: usize = 0,
        count: usize = 0,
        mutex: M = .{},

        pub fn push(self: *Self, io: std.Io, item: T) void {
            while (true) {
                self.mutex.lock(io);
                if (self.count < CAPACITY) {
                    self.buffer[self.tail] = item;
                    self.tail = (self.tail + 1) & MASK;
                    self.count += 1;
                    self.mutex.unlock(io);
                    return;
                }
                self.mutex.unlock(io);
                std.atomic.spinLoopHint();
            }
        }

        pub fn pop(self: *Self, io: std.Io) ?T {
            self.mutex.lock(io);
            defer self.mutex.unlock(io);

            if (self.count == 0) return null;

            const item = self.buffer[self.head];
            self.head = (self.head + 1) & MASK;
            self.count -= 1;
            return item;
        }

        pub fn drain(self: *Self, io: std.Io, out: []T) usize {
            self.mutex.lock(io);
            defer self.mutex.unlock(io);

            const n = @min(self.count, out.len);
            for (0..n) |i| {
                out[i] = self.buffer[self.head];
                self.head = (self.head + 1) & MASK;
            }
            self.count -= n;
            return n;
        }
    };
}

fn Producer(comptime M: type) type {
    return struct {
        fn run(q: *RingQueue(u64, M), io: std.Io) void {
            for (0..ITEMS_PER_PRODUCER) |i| {
                q.push(io, @intCast(i));
            }
        }
    };
}

fn benchPop(comptime M: type, label: []const u8, io: std.Io) !void {
    var q: RingQueue(u64, M) = .{};
    var threads: [PRODUCERS]std.Thread = undefined;

    const start = std.Io.Clock.awake.now(io);

    for (&threads) |*t| {
        t.* = try std.Thread.spawn(.{}, Producer(M).run, .{ &q, io });
    }

    var consumed: u64 = 0;
    var checksum: u64 = 0;
    while (consumed < TOTAL_ITEMS) {
        if (q.pop(io)) |val| {
            checksum += val;
            consumed += 1;
        } else {
            std.atomic.spinLoopHint();
        }
    }

    for (threads) |t| t.join();

    const ms = @as(f64, @floatFromInt(start.untilNow(io, .awake).nanoseconds)) / 1_000_000.0;
    const mops = @as(f64, @floatFromInt(TOTAL_ITEMS)) / (ms * 1000.0);
    std.debug.print("{s:<14} pop()   : {d:8.2} ms | {d:6.2} M ops/s | checksum={d}\n", .{ label, ms, mops, checksum });
}

fn benchDrain(comptime M: type, label: []const u8, io: std.Io) !void {
    var q: RingQueue(u64, M) = .{};
    var threads: [PRODUCERS]std.Thread = undefined;

    const start = std.Io.Clock.awake.now(io);

    for (&threads) |*t| {
        t.* = try std.Thread.spawn(.{}, Producer(M).run, .{ &q, io });
    }

    var batch: [BATCH_SIZE]u64 = undefined;
    var consumed: u64 = 0;
    var checksum: u64 = 0;
    while (consumed < TOTAL_ITEMS) {
        const n = q.drain(io, &batch);
        if (n == 0) {
            std.atomic.spinLoopHint();
            continue;
        }
        for (batch[0..n]) |val| {
            checksum += val;
        }
        consumed += n;
    }

    for (threads) |t| t.join();

    const ms = @as(f64, @floatFromInt(start.untilNow(io, .awake).nanoseconds)) / 1_000_000.0;
    const mops = @as(f64, @floatFromInt(TOTAL_ITEMS)) / (ms * 1000.0);
    std.debug.print("{s:<14} drain() : {d:8.2} ms | {d:6.2} M ops/s | checksum={d}\n", .{ label, ms, mops, checksum });
}

const measurements = [_][]const u8{
    "std-mutex/pop",  "atomic/pop",   "ticket/pop",
    "std-mutex/drain", "atomic/drain", "ticket/drain",
};

fn runMeasurement(io: std.Io, key: []const u8) !bool {
    const eql = std.mem.eql;
    if (eql(u8, key, "std-mutex/pop")) {
        try benchPop(LibMutex, "std Mutex", io);
    } else if (eql(u8, key, "atomic/pop")) {
        try benchPop(AtomicMutex, "AtomicMutex", io);
    } else if (eql(u8, key, "ticket/pop")) {
        try benchPop(TicketMutex, "TicketMutex", io);
    } else if (eql(u8, key, "std-mutex/drain")) {
        try benchDrain(LibMutex, "std Mutex", io);
    } else if (eql(u8, key, "atomic/drain")) {
        try benchDrain(AtomicMutex, "AtomicMutex", io);
    } else if (eql(u8, key, "ticket/drain")) {
        try benchDrain(TicketMutex, "TicketMutex", io);
    } else return false;
    return true;
}

pub fn main(init: std.process.Init.Minimal) !void {
    var io_threaded: std.Io.Threaded = .init(std.heap.page_allocator, .{});
    defer io_threaded.deinit();
    const io = io_threaded.io();

    var it = init.args.iterate();
    _ = it.next();
    if (it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--list")) {
            for (measurements) |m| std.debug.print("{s}\n", .{m});
            return;
        }
        if (!try runMeasurement(io, arg)) {
            std.debug.print("unknown measurement: {s}\n", .{arg});
            std.process.exit(2);
        }
        return;
    }

    std.debug.print("=== Zig Mutex Comparison (4 producers -> 1 consumer, 1M u64, cap=1024) ===\n", .{});
    for (measurements) |m| _ = try runMeasurement(io, m);
}
