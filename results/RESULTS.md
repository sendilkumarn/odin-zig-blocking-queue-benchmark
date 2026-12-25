# Results

- Host: macOS-27.4-arm64-arm-64bit-Mach-O / arm64
- Runs per measurement: 20
- Reported as mean ± stddev of M ops/s
- One process per measurement, order shuffled each run

| Stage | Variant | Op | Lang | ms (mean) | M ops/s (mean ± sd) | median | min | max |
|---|---|---|---|---:|---:|---:|---:|---:|
| 01 | `[Mutex Queue]` | `drain()` | odin | 34.02 | 29.51 ± 1.75 | 29.85 | 23.01 | 31.37 |
| 01 | `[Mutex Queue]` | `drain()` | zig | 47.63 | 21.03 ± 0.88 | 21.05 | 17.98 | 22.24 |
| 01 | `[Mutex Queue]` | `pop()` | odin | 195.30 | 5.14 ± 0.33 | 5.28 | 3.98 | 5.40 |
| 01 | `[Mutex Queue]` | `pop()` | zig | 76.77 | 13.07 ± 0.74 | 13.38 | 10.66 | 13.62 |
| 02 | `AtomicMutex` | `drain()` | odin | 493.37 | 2.16 ± 0.58 | 2.01 | 1.19 | 3.36 |
| 02 | `AtomicMutex` | `drain()` | zig | 173.90 | 5.81 ± 0.60 | 5.76 | 4.81 | 7.24 |
| 02 | `AtomicMutex` | `pop()` | odin | 351.85 | 2.89 ± 0.40 | 2.81 | 2.39 | 4.14 |
| 02 | `AtomicMutex` | `pop()` | zig | 343.44 | 2.94 ± 0.27 | 2.92 | 2.56 | 3.54 |
| 02 | `TicketMutex` | `drain()` | odin | 275.55 | 3.63 ± 0.14 | 3.69 | 3.18 | 3.79 |
| 02 | `TicketMutex` | `drain()` | zig | 252.82 | 3.97 ± 0.23 | 4.06 | 3.43 | 4.18 |
| 02 | `TicketMutex` | `pop()` | odin | 946.77 | 1.06 ± 0.06 | 1.07 | 0.90 | 1.13 |
| 02 | `TicketMutex` | `pop()` | zig | 677.50 | 1.49 ± 0.12 | 1.46 | 1.34 | 1.83 |
| 02 | `std AtomicMutex` | `drain()` | odin | 112.27 | 9.63 ± 2.80 | 8.95 | 5.54 | 15.69 |
| 02 | `std AtomicMutex` | `pop()` | odin | 360.45 | 3.02 ± 0.98 | 2.92 | 1.83 | 5.96 |
| 02 | `std Mutex` | `drain()` | odin | 105.39 | 10.12 ± 2.46 | 9.49 | 4.84 | 14.37 |
| 02 | `std Mutex` | `drain()` | zig | 56.53 | 17.78 ± 1.27 | 17.82 | 15.78 | 19.78 |
| 02 | `std Mutex` | `pop()` | odin | 414.46 | 2.62 ± 0.72 | 2.64 | 1.47 | 4.27 |
| 02 | `std Mutex` | `pop()` | zig | 130.67 | 7.74 ± 0.80 | 7.87 | 5.68 | 9.12 |
| 02 | `std TicketMutex` | `drain()` | odin | 223.14 | 4.62 ± 0.76 | 5.16 | 2.94 | 5.31 |
| 02 | `std TicketMutex` | `pop()` | odin | 897.53 | 1.13 ± 0.14 | 1.10 | 0.85 | 1.43 |
| 03 | `[LF packed]` | `drain()` | odin | 101.84 | 9.84 ± 0.47 | 9.75 | 9.25 | 11.01 |
| 03 | `[LF packed]` | `drain()` | zig | 138.05 | 7.26 ± 0.36 | 7.28 | 6.64 | 8.09 |
| 03 | `[LF packed]` | `pop()` | odin | 101.23 | 9.94 ± 0.83 | 9.82 | 8.70 | 12.12 |
| 03 | `[LF packed]` | `pop()` | zig | 132.19 | 7.58 ± 0.30 | 7.62 | 7.01 | 8.03 |
| 03 | `[LF padded]` | `drain()` | odin | 70.10 | 14.28 ± 0.53 | 14.26 | 13.43 | 15.16 |
| 03 | `[LF padded]` | `drain()` | zig | 119.90 | 8.37 ± 0.51 | 8.27 | 7.80 | 10.15 |
| 03 | `[LF padded]` | `pop()` | odin | 70.30 | 14.27 ± 0.79 | 14.21 | 11.74 | 15.95 |
| 03 | `[LF padded]` | `pop()` | zig | 116.05 | 8.64 ± 0.50 | 8.73 | 7.67 | 9.63 |
| 04 | `[4x SPSC]` | `drain()` | odin | 8.05 | 127.27 ± 23.58 | 122.45 | 103.70 | 212.63 |
| 04 | `[4x SPSC]` | `drain()` | zig | 9.44 | 107.76 ± 15.05 | 100.17 | 91.05 | 143.17 |
| 04 | `[4x SPSC]` | `pop()` | odin | 44.31 | 22.83 ± 2.40 | 23.11 | 16.96 | 26.69 |
| 04 | `[4x SPSC]` | `pop()` | zig | 41.94 | 24.05 ± 2.29 | 23.76 | 20.26 | 27.46 |
| 05 | `[4x SPSC+gate]` | `drain()` | odin | 12.72 | 79.00 ± 5.87 | 77.52 | 68.01 | 89.92 |
| 05 | `[4x SPSC+gate]` | `drain()` | zig | 8.93 | 114.44 ± 15.16 | 120.82 | 70.75 | 129.49 |
| 05 | `[4x SPSC+gate]` | `pop()` | odin | 43.13 | 23.52 ± 2.60 | 23.81 | 15.45 | 27.09 |
| 05 | `[4x SPSC+gate]` | `pop()` | zig | 42.31 | 23.80 ± 2.01 | 23.61 | 20.38 | 26.98 |

## Odin vs Zig

Mean M ops/s. Ratio > 1 favours Odin.

| Stage | Variant | Op | Odin | Zig | Ratio |
|---|---|---|---:|---:|---:|
| 01 | `[Mutex Queue]` | `drain()` | 29.51 | 21.03 | 1.40x |
| 01 | `[Mutex Queue]` | `pop()` | 5.14 | 13.07 | 0.39x |
| 02 | `AtomicMutex` | `drain()` | 2.16 | 5.81 | 0.37x |
| 02 | `AtomicMutex` | `pop()` | 2.89 | 2.94 | 0.98x |
| 02 | `TicketMutex` | `drain()` | 3.63 | 3.97 | 0.92x |
| 02 | `TicketMutex` | `pop()` | 1.06 | 1.49 | 0.71x |
| 02 | `std Mutex` | `drain()` | 10.12 | 17.78 | 0.57x |
| 02 | `std Mutex` | `pop()` | 2.62 | 7.74 | 0.34x |
| 03 | `[LF packed]` | `drain()` | 9.84 | 7.26 | 1.36x |
| 03 | `[LF packed]` | `pop()` | 9.94 | 7.58 | 1.31x |
| 03 | `[LF padded]` | `drain()` | 14.28 | 8.37 | 1.71x |
| 03 | `[LF padded]` | `pop()` | 14.27 | 8.64 | 1.65x |
| 04 | `[4x SPSC]` | `drain()` | 127.27 | 107.76 | 1.18x |
| 04 | `[4x SPSC]` | `pop()` | 22.83 | 24.05 | 0.95x |
| 05 | `[4x SPSC+gate]` | `drain()` | 79.00 | 114.44 | 0.69x |
| 05 | `[4x SPSC+gate]` | `pop()` | 23.52 | 23.80 | 0.99x |
