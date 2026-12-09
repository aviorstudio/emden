#!/usr/bin/env python3
"""Run the Emden benchmark and its development-only references, interleaved, and print medians.

    python3 benchmarks/run.py [--rounds 7] [--cpus 10-15] [--programs emden,entt,hecs,bevy]

References are built when their toolchain exists (a C++ compiler for EnTT, cargo for hecs and
bevy_ecs) and skipped otherwise. Nothing here ships with the package. Every program prints
`R <bench> <entities> <ns per entity>` lines; the harness runs the programs round-robin so slow
drift in machine load hits all of them alike, then reports the median per measurement and the
spread (min..max) across rounds.
"""
import argparse
import datetime
import platform
import json
import os
import resource
import shutil
import statistics
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / ".artifacts" / "bench"
ENTT_TAG = "v4.0.0"
ORDER = ["create_empty", "create_bundle3", "destroy3", "add_component", "remove_component",
         "iter1_read", "iter2_read", "iter3_read", "iter2_update", "each1_read", "each2_read", "each3_read",
         "each2_update", "random_read", "change_track"]


REFERENCES = {"entt": f"{ENTT_TAG} (cloned at that tag)", "hecs": "0.11.2 (Cargo.lock)", "bevy_ecs": "0.20.1 (Cargo.lock)"}


def capture(cmd):
    try:
        return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True).stdout.strip()
    except OSError:
        return ""


def machine():
    try:
        cpu = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
    except (OSError, StopIteration):
        cpu = platform.processor()
    return dict(cpu=cpu, logical_cpus=os.cpu_count(), os=platform.platform(), kernel=platform.release())


def compilers():
    return dict(goose=capture(["goose", "--version"]), cc=capture(["cc", "--version"]).splitlines()[:1],
                cxx=capture(["c++", "--version"]).splitlines()[:1], rustc=capture(["rustc", "--version"]))


def run(cmd, **kwargs):
    kwargs.setdefault("cwd", ROOT)
    return subprocess.run(cmd, check=True, **kwargs)


def build_emden(source):
    exe = OUT / "emden-bench"
    run(["goose", "build", "--offline", str(source), "-o", str(exe)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return [str(exe)]


def build_entt():
    cxx = shutil.which("c++") or shutil.which("clang++") or shutil.which("g++")
    if not cxx:
        return None
    src = OUT / "entt-src"
    if not src.exists():
        run(["git", "clone", "-q", "--depth", "1", "--branch", ENTT_TAG, "https://github.com/skypjack/entt.git", str(src)])
    exe = OUT / "entt-bench"
    run([cxx, "-std=c++20", "-O3", "-DNDEBUG", "-fno-sanitize=undefined",
         "-D_LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_NONE", "-I", str(src / "src"),
         "benchmarks/reference/entt/bench.cpp", "-o", str(exe)])
    return [str(exe)]


def build_rust(binary):
    if not shutil.which("cargo"):
        return None
    env = dict(os.environ, CARGO_TARGET_DIR=str(OUT / "rust-target"))
    run(["cargo", "build", "--release", "--bin", binary], cwd=ROOT / "benchmarks" / "reference" / "rust", env=env)
    return [str(OUT / "rust-target" / "release" / binary)]


def timed(cmd, cpus, args):
    """Run once pinned to `cpus`; return stdout and the child's peak resident set in KiB."""
    full = (["taskset", "-c", cpus] if shutil.which("taskset") and cpus else []) + cmd + args
    proc = subprocess.Popen(full, stdout=subprocess.PIPE, text=True)
    out = proc.stdout.read()
    _, status, usage = os.wait4(proc.pid, 0)
    proc.returncode = os.waitstatus_to_exitcode(status)
    if proc.returncode:
        raise SystemExit(f"{' '.join(full)} failed with {proc.returncode}")
    return out, usage.ru_maxrss


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rounds", type=int, default=7)
    parser.add_argument("--cpus", default="")
    parser.add_argument("--programs", default="emden,entt,hecs,bevy")
    parser.add_argument("--emden-source", default="benchmarks/ecs.goose")
    parser.add_argument("--label", default="emden")
    parser.add_argument("--record", action="store_true", help="write benchmarks/results/<date>-<version>.json")
    parser.add_argument("--version", default="")
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    wanted = args.programs.split(",")
    builders = {"emden": lambda: build_emden(ROOT / args.emden_source), "entt": build_entt,
                "hecs": lambda: build_rust("hecs_bench"), "bevy": lambda: build_rust("bevy_bench")}
    programs = {}
    for name in wanted:
        cmd = builders[name]()
        if cmd is None:
            print(f"skipping {name}: toolchain not found", file=sys.stderr)
        else:
            programs[name] = cmd
    names = {"emden": args.label}
    samples = {name: {} for name in programs}
    memory = {}
    for name, cmd in programs.items():
        _, base = timed(cmd, args.cpus, ["mem0"])
        _, peak = timed(cmd, args.cpus, ["mem"])
        memory[name] = (peak - base) * 1024 / 1_000_000
    for round_index in range(args.rounds):
        for name, cmd in programs.items():
            out, _ = timed(cmd, args.cpus, [])
            for line in out.splitlines():
                if line.startswith("R "):
                    _, bench, n, ns = line.split()
                    samples[name].setdefault((bench, int(n)), []).append(float(ns))
        print(f"round {round_index + 1}/{args.rounds} done", file=sys.stderr)
    result = {name: {f"{b}@{n}": values for (b, n), values in data.items()} for name, data in samples.items()}
    result["bytes_per_entity"] = memory
    (OUT / "results.json").write_text(json.dumps(result, indent=1))
    if args.record:
        version = args.version or capture(["git", "describe", "--tags", "--abbrev=0"])
        target = ROOT / "benchmarks" / "results" / f"{datetime.date.today().isoformat()}-{version}.json"
        target.parent.mkdir(exist_ok=True)
        medians = {name: {key: statistics.median(values) for key, values in data.items()} for name, data in result.items() if name != "bytes_per_entity"}
        spreads = {name: {key: [min(values), max(values)] for key, values in data.items()} for name, data in result.items() if name != "bytes_per_entity"}
        target.write_text(json.dumps(dict(
            project="emden", version=args.version or None, commit=capture(["git", "rev-parse", "HEAD"]),
            date=datetime.date.today().isoformat(), pinning=args.cpus or "none", rounds=args.rounds, machine=machine(),
            compilers=compilers(), references=REFERENCES, unit="ns per entity", raw=result, medians=medians,
            spread_min_max=spreads, bytes_per_entity=memory), indent=1))
    columns = list(programs)
    print("ns per entity (median [min-max] over %d interleaved rounds)\n" % args.rounds)
    for n in (10_000, 100_000, 1_000_000):
        print(f"### {n:,} entities\n")
        print("| benchmark | " + " | ".join(names.get(c, c) for c in columns) + " |")
        print("|---|" + "---:|" * len(columns))
        for bench in ORDER:
            cells = []
            for c in columns:
                values = samples[c].get((bench, n))
                cells.append("n/a" if not values else f"{statistics.median(values):.2f} [{min(values):.2f}-{max(values):.2f}]")
            print(f"| {bench} | " + " | ".join(cells) + " |")
        print()
    print("### Memory per entity with three components (bytes, peak resident minus empty process)\n")
    print("| " + " | ".join(names.get(c, c) for c in columns) + " |")
    print("|" + "---:|" * len(columns))
    print("| " + " | ".join(f"{memory[c]:.1f}" for c in columns) + " |")


if __name__ == "__main__":
    main()
