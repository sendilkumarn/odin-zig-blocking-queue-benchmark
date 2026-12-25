const std = @import("std");

const CAPACITY = 1024; // Must be a power of 2
const PRODUCERS = 4;
const ITEMS_PER_PRODUCER = 250_000;
const TOTAL_ITEMS = PRODUCERS * ITEMS_PER_PRODUCER;
const BATCH_SIZE = 64;

pub fn BlockingQueue(comptime T: type, comptime capacity: usize) type {
    comptime std.debug.assert(capacity > 0 and (capacity & (capacity - 1)) == 0);

    return struct {
        const Self = @This();
        pub const Size = u32;
        const bounds: Size = @intCast(capacity);
        const mask: Size = bounds - 1;

        data: [bounds]T = undefined,
        write: Size = 0,
        read: Size = 0,
        len: Size = 0,

        mutex: std.Io.Mutex = .init,
        cond_not_full: std.Io.Condition = .init,
        not_full_waiters: usize = 0,

        pub fn pushForever(self: *Self, io: std.Io, value: T) Size {
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);

            if (self.len == bounds) {
                self.not_full_waiters += 1;
                defer self.not_full_waiters -= 1;
                while (self.len == bounds) {
                    self.cond_not_full.waitUncancelable(io, &self.mutex);
                }
            }

            self.data[self.write] = value;
            self.write = (self.write + 1) & mask;
            self.len += 1;

            return self.len;
        }

        pub fn pop(self: *Self, io: std.Io) ?T {
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);

            if (self.len == 0) return null;

            const n = self.read;
            self.read = (self.read + 1) & mask;
            self.len -= 1;

            if (self.not_full_waiters > 0) self.cond_not_full.signal(io);
            return self.data[n];
        }

        pub fn drain(self: *Self, io: std.Io, out: []T) usize {
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);

            const n = @min(@as(usize, self.len), out.len);
            if (n == 0) return 0;

            for (0..n) |i| {
                out[i] = self.data[self.read];
                self.read = (self.read + 1) & mask;
            }
            self.len -= @intCast(n);

            if (self.not_full_waiters > 0) self.cond_not_full.broadcast(io);
            return n;
        }
    };
}

const Q = BlockingQueue(u64, CAPACITY);

fn producer(q: *Q, io: std.Io) void {
    for (0..ITEMS_PER_PRODUCER) |i| {
        _ = q.pushForever(io, @intCast(i));
    }
}

fn runPopBench(io: std.Io) !void {
    var q: Q = .{};
    var threads: [PRODUCERS]std.Thread = undefined;

    const start = std.Io.Clock.awake.now(io);

    for (&threads) |*t| {
        t.* = try std.Thread.spawn(.{}, producer, .{ &q, io });
    }

    var consumed: u64 = 0;
    var checksum: u64 = 0;
    var empty_polls: u64 = 0;
    while (consumed < TOTAL_ITEMS) {
        if (q.pop(io)) |val| {
            checksum += val;
            consumed += 1;
        } else {
            empty_polls += 1;
            std.Thread.yield() catch {};
        }
    }

    for (threads) |t| t.join();

    const elapsed_ns = start.untilNow(io, .awake).nanoseconds;
    const elapsed_ms = @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000.0;
    const mops = @as(f64, @floatFromInt(TOTAL_ITEMS)) / (elapsed_ms * 1000.0);
    std.debug.print("[Mutex Queue]  pop()   : {d:8.2} ms | {d:6.2} M ops/s | checksum={d}\n", .{ elapsed_ms, mops, checksum });
    std.debug.print("    diag: consumer found the queue empty {d} times in {d} pops\n", .{ empty_polls, TOTAL_ITEMS });
}

fn runDrainBench(io: std.Io) !void {
    var q: Q = .{};
    var threads: [PRODUCERS]std.Thread = undefined;

    const start = std.Io.Clock.awake.now(io);

    for (&threads) |*t| {
        t.* = try std.Thread.spawn(.{}, producer, .{ &q, io });
    }

    var batch: [BATCH_SIZE]u64 = undefined;
    var consumed: u64 = 0;
    var checksum: u64 = 0;
    while (consumed < TOTAL_ITEMS) {
        const n = q.drain(io, &batch);
        if (n == 0) {
            std.Thread.yield() catch {};
            continue;
        }
        for (batch[0..n]) |val| {
            checksum += val;
        }
        consumed += n;
    }

    for (threads) |t| t.join();

    const elapsed_ns = start.untilNow(io, .awake).nanoseconds;
    const elapsed_ms = @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000.0;
    const mops = @as(f64, @floatFromInt(TOTAL_ITEMS)) / (elapsed_ms * 1000.0);
    std.debug.print("[Mutex Queue]  drain() : {d:8.2} ms | {d:6.2} M ops/s | checksum={d}\n", .{ elapsed_ms, mops, checksum });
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
    for (measurements) |m| _ = try runMeasurement(io, m);
}
