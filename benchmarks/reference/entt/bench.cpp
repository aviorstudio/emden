// EnTT reference for benchmarks/ecs.goose. Development-only: nothing here ships with Emden.
// Same workloads and output format as the Goose, hecs and bevy_ecs programs.
#include <entt/entt.hpp>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

struct Position { float x, y; };
struct Velocity { float x, y; };
struct Mass { float value; };

static int64_t now_ns() {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}
static void report(const char *name, int64_t n, int64_t ns, int64_t ops) {
    std::printf("R %s %lld %.17g\n", name, (long long)n, (double)ns / (double)ops);
}

static std::vector<entt::entity> *g_changes;
static void on_update(entt::registry &, entt::entity e) { g_changes->push_back(e); }

static void reserve_all(entt::registry &r, int64_t n) {
    r.storage<entt::entity>().reserve(n);
    r.storage<Position>().reserve(n);
    r.storage<Velocity>().reserve(n);
    r.storage<Mass>().reserve(n);
}

static void run(int64_t n) {
    const int64_t reps = 3000000 / n < 3 ? 3 : 3000000 / n;
    entt::registry world;
    reserve_all(world, n);
    std::vector<entt::entity> entities;
    entities.reserve(n);
    volatile double sink_v = 0;
    double sink = 0;
    int64_t total = 0;

    for (int64_t rep = 0; rep < reps; rep++) {
        world.clear();
        int64_t t0 = now_ns();
        for (int64_t i = 0; i < n; i++) sink += (double)(uint32_t)entt::to_integral(world.create());
        total += now_ns() - t0;
    }
    report("create_empty", n, total, n * reps);
    total = 0;
    for (int64_t rep = 0; rep < reps; rep++) {
        world.clear();
        int64_t t0 = now_ns();
        for (int64_t i = 0; i < n; i++) {
            auto e = world.create();
            world.emplace<Position>(e, Position{1, 1});
            world.emplace<Velocity>(e, Velocity{1, 2});
            world.emplace<Mass>(e, Mass{2});
            sink += (double)(uint32_t)entt::to_integral(e);
        }
        total += now_ns() - t0;
    }
    report("create_bundle3", n, total, n * reps);

    auto fill = [&]() {
        entities.clear();
        for (int64_t i = 0; i < n; i++) {
            auto e = world.create();
            world.emplace<Position>(e, Position{(float)i, 1});
            world.emplace<Velocity>(e, Velocity{1, 2});
            world.emplace<Mass>(e, Mass{2});
            entities.push_back(e);
        }
    };
    total = 0;
    for (int64_t rep = 0; rep < reps; rep++) {
        world.clear();
        fill();
        int64_t t0 = now_ns();
        for (auto e : entities) world.destroy(e);
        total += now_ns() - t0;
    }
    report("destroy3", n, total, n * reps);

    int64_t add_total = 0, remove_total = 0;
    for (int64_t rep = 0; rep < reps; rep++) {
        world.clear();
        entities.clear();
        for (int64_t i = 0; i < n; i++) {
            auto e = world.create();
            entities.push_back(e);
            world.emplace<Position>(e, Position{(float)i, 1});
        }
        int64_t t0 = now_ns();
        for (auto e : entities) world.emplace<Velocity>(e, Velocity{1, 2});
        int64_t t1 = now_ns();
        for (auto e : entities) world.remove<Velocity>(e);
        int64_t t2 = now_ns();
        add_total += t1 - t0;
        remove_total += t2 - t1;
    }
    report("add_component", n, add_total, n * reps);
    report("remove_component", n, remove_total, n * reps);

    world.clear();
    fill();
    for (int round = 0; round < 2; round++) {
        int64_t t0 = now_ns();
        for (int64_t rep = 0; rep < reps; rep++) {
            for (auto [e, p] : world.view<Position>().each()) sink += p.x;
        }
        if (round == 1) report("iter1_read", n, now_ns() - t0, n * reps);
        t0 = now_ns();
        for (int64_t rep = 0; rep < reps; rep++) {
            for (auto [e, p, v] : world.view<Position, Velocity>().each()) sink += p.x + v.x;
        }
        if (round == 1) report("iter2_read", n, now_ns() - t0, n * reps);
        t0 = now_ns();
        for (int64_t rep = 0; rep < reps; rep++) {
            for (auto [e, p, v, m] : world.view<Position, Velocity, Mass>().each()) sink += p.x + v.x + m.value;
        }
        if (round == 1) report("iter3_read", n, now_ns() - t0, n * reps);
    }
    int64_t t0 = now_ns();
    for (int64_t rep = 0; rep < reps; rep++) {
        for (auto [e, p, v] : world.view<Position, Velocity>().each()) {
            p.x += v.x;
            p.y += v.y;
        }
    }
    report("iter2_update", n, now_ns() - t0, n * reps);

    uint64_t state = 88172645463325252ull;
    for (int64_t i = n - 1; i > 0; i--) {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17;
        int64_t j = (int64_t)(state % (uint64_t)(i + 1));
        std::swap(entities[i], entities[j]);
    }
    t0 = now_ns();
    for (int64_t rep = 0; rep < reps; rep++) {
        for (auto e : entities) sink += world.get<Position>(e).x;
    }
    report("random_read", n, now_ns() - t0, n * reps);

    std::vector<entt::entity> changes;
    changes.reserve(n);
    g_changes = &changes;
    world.on_update<Position>().connect<&on_update>();
    int64_t change_total = 0;
    const int64_t changed = n / 10;
    for (int64_t rep = 0; rep < reps; rep++) {
        changes.clear();
        int64_t c0 = now_ns();
        for (int64_t k = 0; k < changed; k++) world.replace<Position>(entities[k], Position{(float)k, 1});
        int64_t seen = 0;
        for (auto e : changes) seen += (int64_t)(uint32_t)entt::to_integral(e);
        change_total += now_ns() - c0;
        sink += (double)seen;
    }
    report("change_track", n, change_total, changed * reps);
    sink_v = sink;
    (void)sink_v;
}

int main(int argc, char **argv) {
    if (argc > 1 && std::strcmp(argv[1], "mem") == 0) {
        const int64_t n = 1000000;
        entt::registry world;
        reserve_all(world, n);
        uint32_t last = 0;
        for (int64_t i = 0; i < n; i++) {
            auto e = world.create();
            world.emplace<Position>(e, Position{1, 1});
            world.emplace<Velocity>(e, Velocity{1, 2});
            world.emplace<Mass>(e, Mass{2});
            last = (uint32_t)entt::to_integral(e);
        }
        std::printf("slot %u\n", last);
        return 0;
    }
    if (argc > 1 && std::strcmp(argv[1], "mem0") == 0) { std::printf("baseline\n"); return 0; }
    for (int64_t n : {10000, 100000, 1000000}) run(n);
    return 0;
}
