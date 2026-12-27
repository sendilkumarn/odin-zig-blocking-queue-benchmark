#!/usr/bin/env python3
"""Build every benchmark, run each one N times, and report averaged results.

Each benchmark binary prints one line per measurement, in the form

    <label>  <op>() :  <ms> ms | <mops> M ops/s | checksum=<n>

Each measurement runs in its own process and the order is shuffled every
repetition. Measured on an M1, the position effect is small (2.7% between
running fourth in a ten-measurement process and running isolated), so this is
hygiene rather than a correction for a large known bias -- it removes order as
a question and makes any single measurement re-runnable on its own.

What is large is run-to-run variance: a single run of the spin-heavy variants
lands anywhere in a ±20% band, which is why the default is many runs and why
the standard deviation is reported next to every mean.

Usage:
    ./runbench.py                      # 10 runs
    ./runbench.py -n 30                # 30 runs
    ./runbench.py -n 20 --stage 04     # only stage 04
    ./runbench.py -n 20 -o results/RESULTS.md
"""

from __future__ import annotations

import argparse
import os
import platform
import random
import re
import shutil
import statistics
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent
BUILD = ROOT / "build"

# Each producer sends the integers 0 through ITEMS_PER_PRODUCER - 1.
PRODUCERS = 4
ITEMS_PER_PRODUCER = 250_000
EXPECTED_CHECKSUM = PRODUCERS * ITEMS_PER_PRODUCER * (ITEMS_PER_PRODUCER - 1) // 2

ODIN_FLAGS = ["-o:speed", "-no-bounds-check"]
ZIG_FLAGS = ["-O", "ReleaseFast"]
# `blood build` is a release build by default. Unlike the Odin and Zig builds
# above it keeps overflow and bounds checks on, which there is no flag to drop.
BLOOD_FLAGS: list[str] = []
BLOOD_PKG = ROOT / "blood"
LANGS = ("odin", "zig", "blood")


def blood_exe() -> str:
    """`blood` installs to ~/.blood/bin, which is often not on PATH."""
    found = shutil.which("blood")
    if found:
        return found
    fallback = Path(os.path.expanduser("~/.blood/bin/blood"))
    if fallback.exists():
        return str(fallback)
    raise SystemExit(
        "blood not found: install it, or add ~/.blood/bin to PATH "
        "(see README). Use --lang to skip it."
    )

# <label>  <op>() :  <ms> ms | <mops> M ops/s | checksum=<n>
LINE_RE = re.compile(
    r"^(?P<label>.*?)\s+(?P<op>pop|drain)\(\)\s*:\s*"
    r"(?P<ms>[\d.]+)\s*ms\s*\|\s*(?P<mops>[\d.]+)\s*M ops/s\s*\|\s*"
    r"checksum=(?P<checksum>\d+)\s*$"
)


@dataclass
class Target:
    stage: str
    lang: str
    source: Path
    measurements: list[str] = field(default_factory=list)

    @property
    def binary(self) -> Path:
        return BUILD / f"{self.source.stem}_{self.lang}"

    @property
    def name(self) -> str:
        return f"{self.stage} {self.lang}"


@dataclass
class Series:
    """Every sample collected for one (stage, lang, label, op) measurement."""

    stage: str
    lang: str
    label: str
    op: str
    ms: list[float] = field(default_factory=list)
    mops: list[float] = field(default_factory=list)

    @property
    def key(self) -> tuple[str, str, str]:
        return (self.stage, self.label, self.op)


def discover() -> list[Target]:
    targets: list[Target] = []
    for src in sorted((ROOT / "odin").glob("*.odin")):
        targets.append(Target(src.stem.split("_")[0], "odin", src))
    for src in sorted((ROOT / "zig").glob("*.zig")):
        targets.append(Target(src.stem.split("_")[0], "zig", src))
    # Only the numbered stage files are entry points; bench.blood is a helper.
    for src in sorted(BLOOD_PKG.glob("*.blood")):
        if re.match(r"^\d\d_", src.name):
            targets.append(Target(src.stem.split("_")[0], "blood", src))
    return sorted(targets, key=lambda t: (t.stage, t.lang))


def build(targets: list[Target]) -> None:
    BUILD.mkdir(exist_ok=True)
    for t in targets:
        cwd = BUILD
        if t.lang == "odin":
            cmd = ["odin", "build", str(t.source), "-file", *ODIN_FLAGS, f"-out:{t.binary}"]
        elif t.lang == "zig":
            cmd = ["zig", "build-exe", str(t.source), *ZIG_FLAGS, f"-femit-bin={t.binary}"]
        else:
            # Entry symbol: 01_mutex_queue.blood -> bq.mutex_queue.main
            entry = f"bq.{t.source.stem.split('_', 1)[1]}.main"
            cmd = [blood_exe(), "build", entry, *BLOOD_FLAGS, "-o", str(t.binary)]
            cwd = BLOOD_PKG
        print(f"  building {t.name:<12} ", end="", flush=True)
        proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
        if proc.returncode != 0:
            print("FAILED")
            sys.stderr.write(proc.stdout + proc.stderr)
            raise SystemExit(f"build failed: {' '.join(cmd)}")
        print("ok")


def list_measurements(target: Target) -> list[str]:
    proc = subprocess.run([str(target.binary), "--list"], capture_output=True, text=True, cwd=ROOT)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout + proc.stderr)
        raise SystemExit(f"{target.binary} --list exited {proc.returncode}")
    keys = [ln.strip() for ln in (proc.stdout + proc.stderr).splitlines() if ln.strip()]
    if not keys:
        raise SystemExit(f"{target.binary} --list produced nothing")
    return keys


def run_once(target: Target, measurement: str | None = None) -> list[tuple[str, str, float, float]]:
    cmd = [str(target.binary)]
    if measurement is not None:
        cmd.append(measurement)
    proc = subprocess.run(cmd, capture_output=True, text=True, cwd=ROOT)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout + proc.stderr)
        raise SystemExit(f"{' '.join(cmd)} exited {proc.returncode}")

    out: list[tuple[str, str, float, float]] = []
    for line in (proc.stdout + proc.stderr).splitlines():
        m = LINE_RE.match(line)
        if m:
            checksum = int(m["checksum"])
            if checksum != EXPECTED_CHECKSUM:
                raise SystemExit(
                    f"{target.name} {m['label'].strip()} {m['op']}(): "
                    f"expected checksum {EXPECTED_CHECKSUM}, got {checksum}"
                )
            out.append((
                m["label"].strip(),
                m["op"],
                float(m["ms"]),
                float(m["mops"]),
            ))
    if not out:
        raise SystemExit(f"{' '.join(cmd)} produced no parsable result lines")
    if measurement is not None and len(out) != 1:
        raise SystemExit(f"{' '.join(cmd)} produced {len(out)} results, expected one")
    return out


def collect(targets: list[Target], runs: int, warmup: int, seed: int) -> dict[tuple, Series]:
    series: dict[tuple, Series] = {}
    jobs = [(t, m) for t in targets for m in t.measurements]
    rng = random.Random(seed)

    for i in range(warmup):
        print(f"  warmup {i + 1}/{warmup} ({len(jobs)} measurements)", flush=True)
        for t, m in jobs:
            run_once(t, m)

    for i in range(runs):
        order = jobs[:]
        rng.shuffle(order)
        print(f"  run {i + 1}/{runs} ({len(order)} measurements)", flush=True)
        for t, m in order:
            for label, op, ms, mops in run_once(t, m):
                k = (t.stage, t.lang, label, op)
                s = series.setdefault(k, Series(t.stage, t.lang, label, op))
                s.ms.append(ms)
                s.mops.append(mops)
    return series


def stats(xs: list[float]) -> dict[str, float]:
    return {
        "mean": statistics.fmean(xs),
        "median": statistics.median(xs),
        "stddev": statistics.stdev(xs) if len(xs) > 1 else 0.0,
        "min": min(xs),
        "max": max(xs),
    }


def render(series: dict[tuple, Series], runs: int, host: str) -> str:
    lines: list[str] = []
    w = lines.append

    w(f"Host: {host}")
    w(f"Runs: {runs} (mean +/- stddev over {runs} runs, one process per")
    w("      measurement, order shuffled each run)")
    w("")

    hdr = f"{'stage':<6} {'lang':<5} {'variant':<14} {'op':<6} {'ms (mean)':>12} {'M ops/s (mean)':>18} {'median':>9} {'min':>9} {'max':>9}"
    w(hdr)
    w("-" * len(hdr))

    for k in sorted(series, key=lambda k: (k[0], k[2], k[3], k[1])):
        s = series[k]
        ms = stats(s.ms)
        mo = stats(s.mops)
        w(
            f"{s.stage:<6} {s.lang:<5} {s.label:<14} {s.op + '()':<6} "
            f"{ms['mean']:>8.2f}±{ms['stddev']:<5.1f}"
            f"{mo['mean']:>10.2f}±{mo['stddev']:<6.2f}"
            f"{mo['median']:>9.2f} {mo['min']:>9.2f} {mo['max']:>9.2f}"
        )

    # Side by side wherever more than one language ran the same
    # (stage, variant, op).
    shared, langs = compare_rows(series)
    if shared:
        w("")
        w("Side by side (mean M ops/s; * marks the fastest)")
        hdr2 = f"{'stage':<6} {'variant':<14} {'op':<6}" + "".join(f"{lg:>12}" for lg in langs)
        w(hdr2)
        w("-" * len(hdr2))
        for k in sorted(shared):
            stage, label, op = k
            row = f"{stage:<6} {label:<14} {op + '()':<6}"
            means = shared[k]
            best = max(means.values())
            for lg in langs:
                if lg in means:
                    mark = "*" if means[lg] == best else " "
                    row += f"{means[lg]:>11.2f}{mark}"
                else:
                    row += f"{'-':>12}"
            w(row)

    return "\n".join(lines)


def compare_rows(
    series: dict[tuple, Series],
) -> tuple[dict[tuple[str, str, str], dict[str, float]], list[str]]:
    """Mean M ops/s per language for each measurement more than one language ran."""
    pairs: dict[tuple[str, str, str], dict[str, Series]] = {}
    for s in series.values():
        pairs.setdefault(s.key, {})[s.lang] = s
    shared = {
        k: {lg: statistics.fmean(v[lg].mops) for lg in v}
        for k, v in pairs.items()
        if len(v) > 1
    }
    present = {lg for means in shared.values() for lg in means}
    return shared, [lg for lg in LANGS if lg in present]


def render_markdown(series: dict[tuple, Series], runs: int, host: str) -> str:
    out: list[str] = ["# Results", "", f"- Host: {host}", f"- Runs per measurement: {runs}",
                      "- Reported as mean ± stddev of M ops/s",
                      "- One process per measurement, order shuffled each run", "",
                      "| Stage | Variant | Op | Lang | ms (mean) | M ops/s (mean ± sd) | median | min | max |",
                      "|---|---|---|---|---:|---:|---:|---:|---:|"]
    for k in sorted(series, key=lambda k: (k[0], k[2], k[3], k[1])):
        s = series[k]
        ms, mo = stats(s.ms), stats(s.mops)
        out.append(
            f"| {s.stage} | `{s.label}` | `{s.op}()` | {s.lang} | {ms['mean']:.2f} | "
            f"{mo['mean']:.2f} ± {mo['stddev']:.2f} | {mo['median']:.2f} | {mo['min']:.2f} | {mo['max']:.2f} |"
        )

    shared, langs = compare_rows(series)
    if shared:
        out += ["", "## Side by side", "",
                "Mean M ops/s, for every measurement more than one language ran. "
                "**Bold** marks the fastest.", "",
                "| Stage | Variant | Op | " + " | ".join(langs) + " |",
                "|---|---|---|" + "---:|" * len(langs)]
        for k in sorted(shared):
            stage, label, op = k
            means = shared[k]
            best = max(means.values())
            cells = []
            for lg in langs:
                if lg not in means:
                    cells.append("–")
                elif means[lg] == best:
                    cells.append(f"**{means[lg]:.2f}**")
                else:
                    cells.append(f"{means[lg]:.2f}")
            out.append(f"| {stage} | `{label}` | `{op}()` | " + " | ".join(cells) + " |")

    return "\n".join(out) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-n", "--runs", type=int, default=10, help="measured runs per benchmark (default 10)")
    ap.add_argument("-w", "--warmup", type=int, default=1, help="unmeasured warmup runs (default 1)")
    ap.add_argument("--stage", action="append", help="only this stage prefix, e.g. 04 (repeatable)")
    ap.add_argument("--lang", action="append", choices=list(LANGS),
                    help="only this language (repeatable)")
    ap.add_argument("--no-build", action="store_true", help="reuse binaries already in build/")
    ap.add_argument("--seed", type=int, default=1, help="seed for measurement-order shuffling")
    ap.add_argument("-o", "--output", type=Path, help="also write a markdown table here")
    args = ap.parse_args()

    if args.runs < 1 or args.warmup < 0:
        ap.error("runs must be positive and warmup must be nonnegative")

    targets = discover()
    if args.stage:
        targets = [t for t in targets if t.stage in args.stage]
    if args.lang:
        targets = [t for t in targets if t.lang in args.lang]
    if not targets:
        raise SystemExit("no benchmarks matched")

    host = f"{platform.platform()} / {platform.machine()}"

    if not args.no_build:
        print("Building:")
        build(targets)
    missing = [t.binary for t in targets if not t.binary.exists()]
    if missing:
        raise SystemExit(f"missing binaries: {missing} (drop --no-build)")

    for t in targets:
        t.measurements = list_measurements(t)
    total = sum(len(t.measurements) for t in targets)

    print(f"\nRunning {total} measurements x {args.runs} runs, one process each:")
    series = collect(targets, args.runs, args.warmup, args.seed)

    report = render(series, args.runs, host)
    print("\n" + report)

    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(render_markdown(series, args.runs, host))
        print(f"\nwrote {args.output}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
