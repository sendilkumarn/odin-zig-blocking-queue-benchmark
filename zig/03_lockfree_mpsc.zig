//! Stage 3: drop the lock entirely.
//!
//! A Vyukov bounded MPMC queue, used here as an MPSC queue: many producers
//! CAS for an enqueue slot, and the single consumer owns `dequeue_pos`
//! outright, so the read side needs no atomic read-modify-write at all.
//!
//! Compare padded and packed cells with the same shared cursor.
//!
//! Mirrors odin/03_lockfree_mpsc.odin.

const std = @import("std");

const LINE_BYTES = 128; // Fixed layout for the Apple M1 benchmark.
const CAPACITY = 1024; // Must be a power of 2
const MASK: usize = CAPACITY - 1;
const PRODUCERS = 4;
const ITEMS_PER_PRODUCER = 250_000;
const TOTAL_ITEMS = PRODUCERS * ITEMS_PER_PRODUCER;
const BATCH_SIZE = 64;

const PADDED = LINE_BYTES - @sizeOf(usize) - @sizeOf(u64);
const PACKED = 0;

pub fn Cell(comptime T: type, comptime pad: usize) type {
    return struct {
        seq: std.atomic.Value(usize) = .init(0),
        data: T = undefined,
        _pad: [pad]u8 = undefined,
    };
}

pub fn MpscQueue(comptime T: type, comptime pad: usize) type {
    return struct {
        const Self = @This();

        buffer: [CAPACITY]Cell(T, pad) align(LINE_BYTES) = undefined,
        enqueue_pos: std.atomic.Value(usize) align(LINE_BYTES) = .init(0),
        dequeue_pos: usize align(LINE_BYTES) = 0,

        pub fn init(self: *Self) void {
            for (&self.buffer, 0..) |*cell, i| {
                cell.seq = .init(i);
            }
            self.enqueue_pos = .init(0);
            self.dequeue_pos = 0;
        }

        pub fn push(self: *Self, item: T) void {
            var cell: *Cell(T, pad) = undefined;
            var pos = self.enqueue_pos.load(.monotonic);

            while (true) {
                cell = &self.buffer[pos & MASK];
                const seq = cell.seq.load(.acquire);
                const diff = @as(isize, @bitCast(seq)) -% @as(isize, @bitCast(pos));

                if (diff == 0) {
                    if (self.enqueue_pos.cmpxchgWeak(pos, pos +% 1, .monotonic, .monotonic)) |old_pos| {
                        pos = old_pos;
                    } else {
                        break;
                    }
                } else if (diff < 0) {
                    // Queue is full; back off briefly and retry
                    std.atomic.spinLoopHint();
                    pos = self.enqueue_pos.load(.monotonic);
                } else {
                    // Another producer claimed this slot first
                    pos = self.enqueue_pos.load(.monotonic);
                }
            }

            cell.data = item;
            cell.seq.store(pos +% 1, .release);
        }

        pub fn pop(self: *Self) ?T {
            const pos = self.dequeue_pos;
            const cell = &self.buffer[pos & MASK];
            const seq = cell.seq.load(.acquire);
            const diff = @as(isize, @bitCast(seq)) -% @as(isize, @bitCast(pos +% 1));

            if (diff < 0) return null;

            const item = cell.data;
            cell.seq.store(pos +% CAPACITY, .release);
            self.dequeue_pos = pos +% 1;
            return item;
        }

        pub fn drain(self: *Self, out: []T) usize {
            var n: usize = 0;
            var pos = self.dequeue_pos;

            while (n < out.len) {
                const cell = &self.buffer[pos & MASK];
                const seq = cell.seq.load(.acquire);
                if (@as(isize, @bitCast(seq)) -% @as(isize, @bitCast(pos +% 1)) < 0) break;

                out[n] = cell.data;
                cell.seq.store(pos +% CAPACITY, .release);
                pos +%= 1;
                n += 1;
            }

            self.dequeue_pos = pos;
            return n;
        }
    };
}

fn Bench(comptime pad: usize) type {
    return struct {
        const Q = MpscQueue(u64, pad);

        fn producer(q: *Q) void {
            for (0..ITEMS_PER_PRODUCER) |i| {
                q.push(@intCast(i));
            }
        }

        fn pop(io: std.Io, label: []const u8) !void {
            var q: Q = .{};
            q.init();

            var threads: [PRODUCERS]std.Thread = undefined;
            const start = std.Io.Clock.awake.now(io);

            for (&threads) |*t| {
                t.* = try std.Thread.spawn(.{}, producer, .{&q});
            }

            var consumed: u64 = 0;
            var checksum: u64 = 0;
            while (consumed < TOTAL_ITEMS) {
                if (q.pop()) |val| {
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

        fn drain(io: std.Io, label: []const u8) !void {
            var q: Q = .{};
            q.init();

            var threads: [PRODUCERS]std.Thread = undefined;
            const start = std.Io.Clock.awake.now(io);

            for (&threads) |*t| {
                t.* = try std.Thread.spawn(.{}, producer, .{&q});
            }

            var batch: [BATCH_SIZE]u64 = undefined;
            var consumed: u64 = 0;
            var checksum: u64 = 0;
            while (consumed < TOTAL_ITEMS) {
                const n = q.drain(&batch);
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
    };
}

const measurements = [_][]const u8{ "padded/pop", "padded/drain", "packed/pop", "packed/drain" };

fn runMeasurement(io: std.Io, key: []const u8) !bool {
    const eql = std.mem.eql;
    if (eql(u8, key, "padded/pop")) {
        try Bench(PADDED).pop(io, "[LF padded]");
    } else if (eql(u8, key, "padded/drain")) {
        try Bench(PADDED).drain(io, "[LF padded]");
    } else if (eql(u8, key, "packed/pop")) {
        try Bench(PACKED).pop(io, "[LF packed]");
    } else if (eql(u8, key, "packed/drain")) {
        try Bench(PACKED).drain(io, "[LF packed]");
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

    std.debug.print("=== Zig Lock-Free MPSC (4 producers -> 1 consumer, 1M u64, cap=1024) ===\n", .{});
    std.debug.print("    sizeof(Cell) padded={d} packed={d}\n", .{ @sizeOf(Cell(u64, PADDED)), @sizeOf(Cell(u64, PACKED)) });
    for (measurements) |m| _ = try runMeasurement(io, m);
}
