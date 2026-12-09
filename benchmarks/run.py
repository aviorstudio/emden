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


CONFIGS = ("baseline", "native")  # the CPU target of every program: what a plain compiler gives, and -march=native


def probe_flags(flag):
    run_probe = subprocess.run(["cc", *flag, "-dM", "-E", "-x", "c", os.devnull], capture_output=True, text=True)
    return run_probe.returncode == 0 and "__AVX2__" not in run_probe.stdout


def cc_flags(config):
    """C and C++ flags that fix the CPU target, the same for Goose's generated C and the C references.

    Baseline is the compiler's default x86-64 (SSE2) target; Zig cc defaults to the host CPU instead, so it is
    pinned with -mcpu=baseline. Native is -march=native."""
    if config == "native":
        return ["-march=native"]
    if probe_flags(["-march=x86-64"]):
        return ["-march=x86-64", "-mtune=generic"]
    if probe_flags(["-mcpu=baseline"]):  # Zig cc does not parse -march=x86-64; baseline is its generic target
        return ["-mcpu=baseline"]
    return []


def rust_flags(config):
    return "-C target-cpu=native" if config == "native" else ""


def toolchain(config):
    """Environment whose `cc` and `c++` add the config's flags, for Goose's C build and the C references."""
    flags = cc_flags(config)
    shim = OUT / f"shim-{config}"
    shim.mkdir(parents=True, exist_ok=True)
    for name in ("cc", "c++"):
        real = shutil.which(name)
        if real:
            script = shim / name
            script.write_text('#!/bin/sh\nexec "%s" %s "$@"\n' % (real, " ".join(flags)))
            script.chmod(0o755)
    return dict(os.environ, PATH=str(shim) + os.pathsep + os.environ["PATH"]), flags


def describe(config):
    return dict(goose_cc="cc -O2 " + " ".join(cc_flags(config)), entt="c++ -O3 " + " ".join(cc_flags(config)),
                rust="RUSTFLAGS='%s' (opt-level 3, lto)" % rust_flags(config), compiler_default_native=not probe_flags([]))


def run(cmd, **kwargs):
    kwargs.setdefault("cwd", ROOT)
    return subprocess.run(cmd, check=True, **kwargs)


def build_emden(source, config):
    exe = OUT / f"emden-bench-{config}"
    env, _ = toolchain(config)
    run(["goose", "build", "--offline", str(source), "-o", str(exe)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
    return [str(exe)]


def build_entt(config):
    env, _ = toolchain(config)
    cxx = shutil.which("c++", path=env["PATH"]) or shutil.which("clang++") or shutil.which("g++")
    if not cxx:
        return None
    src = OUT / "entt-src"
    if not src.exists():
        run(["git", "clone", "-q", "--depth", "1", "--branch", ENTT_TAG, "https://github.com/skypjack/entt.git", str(src)])
    exe = OUT / f"entt-bench-{config}"
    run([cxx, "-std=c++20", "-O3", "-DNDEBUG", "-fno-sanitize=undefined",
         "-D_LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_NONE", "-I", str(src / "src"),
         "benchmarks/reference/entt/bench.cpp", "-o", str(exe)], env=env)
    return [str(exe)]


def build_rust(binary, config):
    if not shutil.which("cargo"):
        return None
    env = dict(os.environ, CARGO_TARGET_DIR=str(OUT / f"rust-target-{config}"), RUSTFLAGS=rust_flags(config))
    run(["cargo", "build", "--release", "--bin", binary], cwd=ROOT / "benchmarks" / "reference" / "rust", env=env)
    return [str(OUT / f"rust-target-{config}" / "release" / binary)]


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
    parser.add_argument("--config", default="baseline", choices=CONFIGS, help="CPU target of every program: generic x86-64 (the default, and the only one published) or native")
    parser.add_argument("--record", action="store_true", help="write benchmarks/results/<date>-<version>.json")
    parser.add_argument("--version", default="")
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    wanted = args.programs.split(",")
    builders = {"emden": lambda: build_emden(ROOT / args.emden_source, args.config), "entt": lambda: build_entt(args.config),
                "hecs": lambda: build_rust("hecs_bench", args.config), "bevy": lambda: build_rust("bevy_bench", args.config)}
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
            compilers=compilers(), references=REFERENCES, configuration=args.config, flags=describe(args.config), unit="ns per entity", raw=result, medians=medians,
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
