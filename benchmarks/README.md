# Emden benchmarks

`mise run bench` runs the same workloads in Emden, EnTT, hecs and bevy_ecs and prints the median in nanoseconds per entity at 10,000, 100,000 and 1,000,000 entities, plus memory per entity. Benchmarks never run in `mise run test`.

- `ecs.goose` is the Emden program. `reference/entt` is EnTT v4.0.0 (cloned at that tag into `.artifacts/bench`, `-O3 -DNDEBUG`); `reference/rust` builds hecs 0.11.2 and bevy_ecs 0.20.1 (`Cargo.lock`, `rust-toolchain.toml`, release, LTO, one codegen unit). References are development-only and built when their toolchain exists.
- Workloads: create an empty entity, create with three components, destroy, add and remove one component, walk one, two and three components, a read-modify-write walk, shuffled handle reads and change tracking. Emden's `each` family has its own rows (`each1_read` to `each2_update`); the other engines have no equivalent API.
- `run.py` builds the programs, pins them (`--cpus 10-12` or `BENCH_CPUS`), runs them round-robin for `--rounds` rounds and reports the median with min and max. `--record` writes `results/<date>-<version>.json` with the machine, kernel, compilers, reference versions, commit, pinning, raw runs, medians and spread. `--emden-source` runs another harness file, which is how two Emden builds are compared A/B.
- Memory is the peak resident size of a process that creates a million entities with three components, minus an empty process.
- The machine is shared in practice: compare medians of interleaved runs, and treat rows within 10 percent as indistinguishable.

Results are committed for each release under `results/`; the documentation site's Benchmarks page is written from the newest one.
