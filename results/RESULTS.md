# Results

- Host: macOS-27.4-arm64-arm-64bit-Mach-O / arm64
- Runs per measurement: 10
- Reported as mean ± stddev of M ops/s
- One process per measurement, order shuffled each run

| Stage | Variant | Op | Lang | ms (mean) | M ops/s (mean ± sd) | median | min | max |
|---|---|---|---|---:|---:|---:|---:|---:|
| 01 | `[Mutex Queue]` | `drain()` | blood | 114.01 | 8.98 ± 1.39 | 9.31 | 6.54 | 10.61 |
| 01 | `[Mutex Queue]` | `drain()` | odin | 37.28 | 26.90 ± 1.51 | 27.16 | 23.48 | 29.50 |
| 01 | `[Mutex Queue]` | `drain()` | zig | 51.51 | 19.68 ± 2.35 | 20.38 | 15.97 | 22.90 |
| 01 | `[Mutex Queue]` | `pop()` | blood | 544.38 | 1.88 ± 0.24 | 1.96 | 1.23 | 2.01 |
| 01 | `[Mutex Queue]` | `pop()` | odin | 196.19 | 5.15 ± 0.55 | 5.29 | 4.20 | 5.68 |
| 01 | `[Mutex Queue]` | `pop()` | zig | 80.96 | 12.54 ± 1.54 | 13.44 | 9.57 | 13.87 |
| 02 | `AtomicMutex` | `drain()` | blood | 3699.19 | 0.36 ± 0.21 | 0.32 | 0.14 | 0.78 |
| 02 | `AtomicMutex` | `drain()` | odin | 114.15 | 8.89 ± 1.03 | 9.30 | 6.29 | 9.61 |
| 02 | `AtomicMutex` | `drain()` | zig | 165.45 | 6.14 ± 0.87 | 6.05 | 5.05 | 8.03 |
| 02 | `AtomicMutex` | `pop()` | blood | 11197.96 | 0.16 ± 0.12 | 0.14 | 0.03 | 0.42 |
| 02 | `AtomicMutex` | `pop()` | odin | 930.03 | 1.58 ± 0.89 | 1.68 | 0.49 | 3.18 |
| 02 | `AtomicMutex` | `pop()` | zig | 434.86 | 2.30 ± 0.10 | 2.30 | 2.16 | 2.44 |
| 02 | `TicketMutex` | `drain()` | blood | 193.72 | 5.20 ± 0.47 | 5.34 | 4.27 | 5.75 |
| 02 | `TicketMutex` | `drain()` | odin | 214.82 | 4.73 ± 0.57 | 5.04 | 3.57 | 5.18 |
| 02 | `TicketMutex` | `drain()` | zig | 213.85 | 4.70 ± 0.35 | 4.75 | 3.86 | 5.03 |
| 02 | `TicketMutex` | `pop()` | blood | 464.57 | 2.24 ± 0.51 | 2.17 | 1.65 | 3.40 |
| 02 | `TicketMutex` | `pop()` | odin | 958.01 | 1.05 ± 0.11 | 1.06 | 0.85 | 1.23 |
| 02 | `TicketMutex` | `pop()` | zig | 755.22 | 1.35 ± 0.18 | 1.40 | 0.98 | 1.54 |
| 02 | `std AtomicMutex` | `drain()` | odin | 107.27 | 9.80 ± 2.33 | 9.44 | 6.82 | 13.80 |
| 02 | `std AtomicMutex` | `pop()` | odin | 373.81 | 3.05 ± 1.17 | 2.96 | 1.70 | 5.36 |
| 02 | `std Mutex` | `drain()` | blood | 91.83 | 10.97 ± 0.89 | 11.34 | 8.58 | 11.60 |
| 02 | `std Mutex` | `drain()` | odin | 104.61 | 9.96 ± 2.15 | 9.73 | 7.00 | 13.73 |
| 02 | `std Mutex` | `drain()` | zig | 55.22 | 18.32 ± 1.94 | 18.84 | 14.19 | 20.49 |
| 02 | `std Mutex` | `pop()` | blood | 292.55 | 3.47 ± 0.41 | 3.48 | 2.49 | 3.98 |
| 02 | `std Mutex` | `pop()` | odin | 277.71 | 3.69 ± 0.61 | 3.71 | 2.78 | 4.84 |
| 02 | `std Mutex` | `pop()` | zig | 158.35 | 6.66 ± 1.46 | 7.38 | 4.10 | 8.12 |
| 02 | `std TicketMutex` | `drain()` | odin | 217.30 | 4.70 ± 0.63 | 4.85 | 3.13 | 5.29 |
| 02 | `std TicketMutex` | `pop()` | odin | 1050.50 | 0.97 ± 0.14 | 1.02 | 0.70 | 1.15 |
| 03 | `[LF packed]` | `drain()` | blood | 131.70 | 7.60 ± 0.29 | 7.62 | 7.26 | 8.04 |
| 03 | `[LF packed]` | `drain()` | odin | 97.30 | 10.46 ± 1.67 | 10.07 | 9.20 | 15.01 |
| 03 | `[LF packed]` | `drain()` | zig | 129.72 | 7.72 ± 0.33 | 7.71 | 7.08 | 8.36 |
| 03 | `[LF packed]` | `pop()` | blood | 129.76 | 7.72 ± 0.31 | 7.74 | 7.28 | 8.37 |
| 03 | `[LF packed]` | `pop()` | odin | 96.81 | 10.37 ± 0.73 | 10.29 | 9.18 | 11.50 |
| 03 | `[LF packed]` | `pop()` | zig | 128.90 | 7.77 ± 0.22 | 7.79 | 7.42 | 8.12 |
| 03 | `[LF padded]` | `drain()` | blood | 112.94 | 8.86 ± 0.26 | 8.84 | 8.53 | 9.30 |
| 03 | `[LF padded]` | `drain()` | odin | 70.58 | 14.28 ± 1.31 | 13.94 | 12.27 | 16.04 |
| 03 | `[LF padded]` | `drain()` | zig | 109.86 | 9.12 ± 0.34 | 9.15 | 8.43 | 9.55 |
| 03 | `[LF padded]` | `pop()` | blood | 114.22 | 8.80 ± 0.69 | 8.86 | 7.52 | 9.99 |
| 03 | `[LF padded]` | `pop()` | odin | 70.13 | 14.29 ± 0.67 | 14.48 | 13.14 | 15.12 |
| 03 | `[LF padded]` | `pop()` | zig | 113.44 | 8.85 ± 0.55 | 8.79 | 7.80 | 10.05 |
| 04 | `[4x SPSC]` | `drain()` | blood | 8.41 | 121.47 ± 19.62 | 115.71 | 98.91 | 159.67 |
| 04 | `[4x SPSC]` | `drain()` | odin | 7.58 | 133.67 ± 15.94 | 131.50 | 108.97 | 160.71 |
| 04 | `[4x SPSC]` | `drain()` | zig | 8.96 | 114.85 ± 20.65 | 115.26 | 86.30 | 148.28 |
| 04 | `[4x SPSC]` | `pop()` | blood | 41.42 | 24.42 ± 2.59 | 24.62 | 19.00 | 27.48 |
| 04 | `[4x SPSC]` | `pop()` | odin | 43.15 | 23.48 ± 2.64 | 23.93 | 17.57 | 26.55 |
| 04 | `[4x SPSC]` | `pop()` | zig | 41.16 | 24.50 ± 2.37 | 24.27 | 21.32 | 28.85 |
| 05 | `[4x SPSC+gate]` | `drain()` | blood | 8.09 | 128.76 ± 28.85 | 123.61 | 96.04 | 188.23 |
| 05 | `[4x SPSC+gate]` | `drain()` | odin | 12.28 | 83.12 ± 14.80 | 78.72 | 74.37 | 124.10 |
| 05 | `[4x SPSC+gate]` | `drain()` | zig | 8.52 | 118.38 ± 11.68 | 121.29 | 101.42 | 139.64 |
| 05 | `[4x SPSC+gate]` | `pop()` | blood | 41.48 | 24.36 ± 2.48 | 24.72 | 19.20 | 27.73 |
| 05 | `[4x SPSC+gate]` | `pop()` | odin | 42.38 | 23.96 ± 3.06 | 24.58 | 19.54 | 27.19 |
| 05 | `[4x SPSC+gate]` | `pop()` | zig | 39.45 | 25.52 ± 2.18 | 25.63 | 22.37 | 28.13 |

## Side by side

Mean M ops/s, for every measurement more than one language ran. **Bold** marks the fastest.

| Stage | Variant | Op | odin | zig | blood |
|---|---|---|---:|---:|---:|
| 01 | `[Mutex Queue]` | `drain()` | **26.90** | 19.68 | 8.98 |
| 01 | `[Mutex Queue]` | `pop()` | 5.15 | **12.54** | 1.88 |
| 02 | `AtomicMutex` | `drain()` | **8.89** | 6.14 | 0.36 |
| 02 | `AtomicMutex` | `pop()` | 1.58 | **2.30** | 0.16 |
| 02 | `TicketMutex` | `drain()` | 4.73 | 4.70 | **5.20** |
| 02 | `TicketMutex` | `pop()` | 1.05 | 1.35 | **2.24** |
| 02 | `std Mutex` | `drain()` | 9.96 | **18.32** | 10.97 |
| 02 | `std Mutex` | `pop()` | 3.69 | **6.66** | 3.47 |
| 03 | `[LF packed]` | `drain()` | **10.46** | 7.72 | 7.60 |
| 03 | `[LF packed]` | `pop()` | **10.37** | 7.77 | 7.72 |
| 03 | `[LF padded]` | `drain()` | **14.28** | 9.12 | 8.86 |
| 03 | `[LF padded]` | `pop()` | **14.29** | 8.85 | 8.80 |
| 04 | `[4x SPSC]` | `drain()` | **133.67** | 114.85 | 121.47 |
| 04 | `[4x SPSC]` | `pop()` | 23.48 | **24.50** | 24.42 |
| 05 | `[4x SPSC+gate]` | `drain()` | 83.12 | 118.38 | **128.76** |
| 05 | `[4x SPSC+gate]` | `pop()` | 23.96 | **25.52** | 24.36 |
