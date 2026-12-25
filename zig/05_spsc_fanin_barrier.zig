const std = @import("std");

const LINE_BYTES = 128; // Fixed layout for the Apple M1 benchmark.
const CAPACITY = 1024; // Must be a power of 2
const MASK: usize = CAPACITY - 1;
const PRODUCERS = 4;
const ITEMS_PER_PRODUCER = 250_000;
const TOTAL_ITEMS = PRODUCERS * ITEMS_PER_PRODUCER;
const BATCH_SIZE = 64;

pub fn SpscQueue(comptime T: type) type {
    return struct {
        const Self = @This();

        tail: std.atomic.Value(usize) align(LINE_BYTES) = std.atomic.Value(usize).init(0),
        head_cache: usize = 0,

        head: std.atomic.Value(usize) align(LINE_BYTES) = std.atomic.Value(usize).init(0),
        tail_cache: usize = 0,

        buffer: [CAPACITY]T align(LINE_BYTES) = undefined,

        pub fn push(self: *Self, item: T) void {
            const tail = self.tail.raw;
            while (tail -% self.head_cache >= CAPACITY) {
                self.head_cache = self.head.load(.acquire);
                if (tail -% self.head_cache >= CAPACITY) {
                    std.atomic.spinLoopHint();
                }
            }
            self.buffer[tail & MASK] = item;
            self.tail.store(tail +% 1, .release);
        }

        pub fn pop(self: *Self) ?T {
            const head = self.head.raw;
            if (head == self.tail_cache) {
                self.tail_cache = self.tail.load(.acquire);
                if (head == self.tail_cache) {
                    return null;
                }
            }
            const item = self.buffer[head & MASK];
            self.head.store(head +% 1, .release);
            return item;
        }

        pub fn drain(self: *Self, out: []T) usize {
            const head = self.head.raw;
            var avail = self.tail_cache -% head;
            if (avail == 0) {
                self.tail_cache = self.tail.load(.acquire);
                avail = self.tail_cache -% head;
                if (avail == 0) {
                    return 0;
                }
            }

            const n = @min(avail, out.len);
            for (0..n) |i| {
                out[i] = self.buffer[(head +% i) & MASK];
            }

            self.head.store(head +% n, .release);
            return n;
        }
    };
}

const ProducerArgs = struct {
    q: *SpscQueue(u64),
    ready: *std.atomic.Value(usize),
    go: *std.atomic.Value(bool),
};

fn producer(args: *ProducerArgs) void {
    _ = args.ready.fetchAdd(1, .release);
    while (!args.go.load(.acquire)) {
        std.atomic.spinLoopHint();
    }
    for (0..ITEMS_PER_PRODUCER) |i| {
        args.q.push(@intCast(i));
    }
}

fn runPopBench(io: std.Io) !void {
    var queues: [PRODUCERS]SpscQueue(u64) = [_]SpscQueue(u64){.{}} ** PRODUCERS;
    var args: [PRODUCERS]ProducerArgs = undefined;
    var threads: [PRODUCERS]std.Thread = undefined;
    var ready = std.atomic.Value(usize).init(0);
    var go = std.atomic.Value(bool).init(false);

    for (&threads, &queues, &args) |*t, *q, *a| {
        a.* = .{ .q = q, .ready = &ready, .go = &go };
        t.* = try std.Thread.spawn(.{}, producer, .{a});
    }

    while (ready.load(.acquire) < PRODUCERS) {
        std.atomic.spinLoopHint();
    }

    const start = std.Io.Clock.awake.now(io);
    go.store(true, .release);

    var consumed: u64 = 0;
    var checksum: u64 = 0;
    while (consumed < TOTAL_ITEMS) {
        var got_any = false;
        for (&queues) |*q| {
            if (q.pop()) |val| {
                checksum += val;
                consumed += 1;
                got_any = true;
            }
        }
        if (!got_any) {
            std.atomic.spinLoopHint();
        }
    }

    const elapsed_ns = start.untilNow(io, .awake).nanoseconds;

    for (threads) |t| t.join();

    const ms = @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000.0;
    const mops = @as(f64, @floatFromInt(TOTAL_ITEMS)) / (ms * 1000.0);
    std.debug.print("[4x SPSC+gate] pop()   : {d:8.2} ms | {d:6.2} M ops/s | checksum={d}\n", .{ ms, mops, checksum });
}

fn runDrainBench(io: std.Io) !void {
    var queues: [PRODUCERS]SpscQueue(u64) = [_]SpscQueue(u64){.{}} ** PRODUCERS;
    var args: [PRODUCERS]ProducerArgs = undefined;
    var threads: [PRODUCERS]std.Thread = undefined;
    var ready = std.atomic.Value(usize).init(0);
    var go = std.atomic.Value(bool).init(false);

    for (&threads, &queues, &args) |*t, *q, *a| {
        a.* = .{ .q = q, .ready = &ready, .go = &go };
        t.* = try std.Thread.spawn(.{}, producer, .{a});
    }

    while (ready.load(.acquire) < PRODUCERS) {
        std.atomic.spinLoopHint();
    }

    var batch: [BATCH_SIZE]u64 = undefined;
    var consumed: u64 = 0;
    var checksum: u64 = 0;

    const start = std.Io.Clock.awake.now(io);
    go.store(true, .release);

    while (consumed < TOTAL_ITEMS) {
        var got_any = false;
        for (&queues) |*q| {
            const n = q.drain(&batch);
            if (n > 0) {
                for (batch[0..n]) |val| {
                    checksum += val;
                }
                consumed += n;
                got_any = true;
            }
        }
        if (!got_any) {
            std.atomic.spinLoopHint();
        }
    }

    const elapsed_ns = start.untilNow(io, .awake).nanoseconds;

    for (threads) |t| t.join();

    const ms = @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000.0;
    const mops = @as(f64, @floatFromInt(TOTAL_ITEMS)) / (ms * 1000.0);
    std.debug.print("[4x SPSC+gate] drain() : {d:8.2} ms | {d:6.2} M ops/s | checksum={d}\n", .{ ms, mops, checksum });
}

const measurements = [_][]const u8{ "pop", "drain" };

fn runMeasurement(io: std.Io, key: []const u8) !bool {
    if (std.mem.eql(u8, key, "pop")) {
        try runPopBench(io);
    } else if (std.mem.eql(u8, key, "drain")) {
        try runDrainBench(io);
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

    std.debug.print("=== Zig 4x SPSC with Start Barrier (4P -> 1C, 1M u64, cap=1024 each) ===\n", .{});
    for (measurements) |m| _ = try runMeasurement(io, m);
}
