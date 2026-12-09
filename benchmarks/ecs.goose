// Emden benchmark. Prints one `R <bench> <entities> <ns per entity>` line per measurement, the shared
// format of the EnTT, hecs and bevy_ecs reference programs in benchmarks/reference. Run through
// `mise run bench`, which pins processes to cores and takes medians.
import emden from "..";
import os;

struct Position { x: f32, y: f32 }
struct Velocity { x: f32, y: f32 }
struct Mass { value: f32 }
struct Columns {
    position: emden::Store<Position>,
    velocity: emden::Store<Velocity>,
    mass:     emden::Store<Mass>,
}
struct Bundle3 { position: Position, velocity: Velocity, mass: Mass }
struct Row1 { position: Position }
struct Row2 { position: Position, velocity: Velocity }
struct Row3 { position: Position, velocity: Velocity, mass: Mass }

let TOTAL_WORK: i64 = 3000000;

fn make_world(n: i64, changes: i64) -> emden::World<Columns> {
    return emden::world<Columns>(1, n) {
        Columns { emden::store<Position>(n, n, changes), emden::store<Velocity>(n, n), emden::store<Mass>(n, n) }
    };
}

fn report(name: const u8[:], n: i64, ns: i64, ops: i64) {
    print("R ", name, " ", n, " ", ns as f64 / ops);
}

fn fill(world: emden::World<Columns>&, entities: emden::Entity[..]&, n: i64) {
    entities.clear();
    for i: i64 in n {
        let r = emden::spawn(world, Bundle3 { Position { i, 1 }, Velocity { 1, 2 }, Mass { 2 } });
        entities.push(r.entity);
    }
}

// Each walk is its own function so its accumulator stays in a register, the way the references' loops do.
fn walk1(world: emden::World<Columns>&) -> f64 {
    var sum: f64 = 0;
    var cursor = emden::select<Row1>(world);
    var row = Row1 { Position { 0, 0 } };
    while emden::next(world, cursor, row).status == emden::Status.Ok { sum += row.position.x; }
    return sum;
}

fn walk2(world: emden::World<Columns>&) -> f64 {
    var sum: f64 = 0;
    var cursor = emden::select<Row2>(world);
    var row = Row2 { Position { 0, 0 }, Velocity { 0, 0 } };
    while emden::next(world, cursor, row).status == emden::Status.Ok { sum += row.position.x + row.velocity.x; }
    return sum;
}

fn walk3(world: emden::World<Columns>&) -> f64 {
    var sum: f64 = 0;
    var cursor = emden::select<Row3>(world);
    var row = Row3 { Position { 0, 0 }, Velocity { 0, 0 }, Mass { 0 } };
    while emden::next(world, cursor, row).status == emden::Status.Ok {
        sum += row.position.x + row.velocity.x + row.mass.value;
    }
    return sum;
}

fn walk2_update(world: emden::World<Columns>&) {
    var cursor = emden::select<Row2>(world);
    var row = Row2 { Position { 0, 0 }, Velocity { 0, 0 } };
    while true {
        let r = emden::next(world, cursor, row);
        if r.status != emden::Status.Ok { break; }
        row.position.x += row.velocity.x;
        row.position.y += row.velocity.y;
        assert(emden::replace(world, world.stores.position, r.entity, row.position) == emden::Status.Ok);
    }
}

fn each1(world: emden::World<Columns>&) -> f64 {
    var sum: f64 = 0;
    emden::each(world, world.stores.position) { p => sum += p.x; };
    return sum;
}

fn each2(world: emden::World<Columns>&) -> f64 {
    var sum: f64 = 0;
    emden::each(world, world.stores.position, world.stores.velocity) { p, v => sum += p.x + v.x; };
    return sum;
}

fn each3(world: emden::World<Columns>&) -> f64 {
    var sum: f64 = 0;
    emden::each(world, world.stores.position, world.stores.velocity, world.stores.mass) { p, v, m => sum += p.x + v.x + m.value; };
    return sum;
}

fn each2_update(world: emden::World<Columns>&) {
    emden::each(world, world.stores.position, world.stores.velocity) { p, v => p.x += v.x; p.y += v.y; };
}

fn walk_random(world: emden::World<Columns>&, entities: const emden::Entity[:]) -> f64 {
    var sum: f64 = 0;
    var p = Position { 0, 0 };
    for e in entities {
        assert(emden::read(world, world.stores.position, e, p) == emden::Status.Ok);
        sum += p.x;
    }
    return sum;
}

fn run(n: i64) {
    let reps = if TOTAL_WORK / n < 3 { 3 } else { TOTAL_WORK / n };
    var world = make_world(n, 0);
    var entities: emden::Entity[..] = [..n];
    var owner:    u64               = 1;
    var sink:     f64               = 0;

    // create: spawn without components, and spawn with a three-component bundle
    var total: i64 = 0;
    for rep in reps {
        owner++;
        assert(emden::reset(world, owner) == emden::Status.Ok);
        let t0 = clock_ns();
        for i: i64 in n { sink += emden::spawn(world).entity.slot; }
        total += clock_ns() - t0;
    }
    report("create_empty", n, total, n * reps);
    total = 0;
    for rep in reps {
        owner++;
        assert(emden::reset(world, owner) == emden::Status.Ok);
        let t0 = clock_ns();
        for i: i64 in n {
            sink += emden::spawn(world, Bundle3 { Position { 1, 1 }, Velocity { 1, 2 }, Mass { 2 } }).entity.slot;
        }
        total += clock_ns() - t0;
    }
    report("create_bundle3", n, total, n * reps);

    // destroy: despawn entities that carry three components
    total = 0;
    for rep in reps {
        owner++;
        assert(emden::reset(world, owner) == emden::Status.Ok);
        fill(world, entities, n);
        let t0 = clock_ns();
        for e in entities { assert(emden::despawn(world, e) == emden::Status.Ok); }
        total += clock_ns() - t0;
    }
    report("destroy3", n, total, n * reps);

    // add and remove a component on entities that already have a position
    var add_total:    i64 = 0;
    var remove_total: i64 = 0;
    for rep in reps {
        owner++;
        assert(emden::reset(world, owner) == emden::Status.Ok);
        entities.clear();
        for i: i64 in n {
            let r = emden::spawn(world);
            entities.push(r.entity);
            assert(emden::insert(world, world.stores.position, r.entity, Position { i, 1 }) == emden::Status.Ok);
        }
        let t0 = clock_ns();
        for e in entities { assert(emden::insert(world, world.stores.velocity, e, Velocity { 1, 2 }) == emden::Status.Ok); }
        let t1 = clock_ns();
        for e in entities { assert(emden::remove(world, world.stores.velocity, e) == emden::Status.Ok); }
        let t2 = clock_ns();
        add_total += t1 - t0;
        remove_total += t2 - t1;
    }
    report("add_component", n, add_total, n * reps);
    report("remove_component", n, remove_total, n * reps);

    // iteration over one, two and three components (sum of every component read)
    owner++;
    assert(emden::reset(world, owner) == emden::Status.Ok);
    fill(world, entities, n);
    var t0: i64 = 0;
    for round in 2 {  // the second round is the measurement, the first warms the caches
        t0 = clock_ns();
        for rep in reps { sink += walk1(world); }
        if round == 1 { report("iter1_read", n, clock_ns() - t0, n * reps); }
        t0 = clock_ns();
        for rep in reps { sink += walk2(world); }
        if round == 1 { report("iter2_read", n, clock_ns() - t0, n * reps); }
        t0 = clock_ns();
        for rep in reps { sink += walk3(world); }
        if round == 1 { report("iter3_read", n, clock_ns() - t0, n * reps); }
    }

    // iteration that writes back: position += velocity through the checked API
    t0 = clock_ns();
    for rep in reps { walk2_update(world); }
    report("iter2_update", n, clock_ns() - t0, n * reps);

    // the in-place walks: the same sums and the same update, without a checked lookup per component
    for round in 2 {
        t0 = clock_ns();
        for rep in reps { sink += each1(world); }
        if round == 1 { report("each1_read", n, clock_ns() - t0, n * reps); }
        t0 = clock_ns();
        for rep in reps { sink += each2(world); }
        if round == 1 { report("each2_read", n, clock_ns() - t0, n * reps); }
        t0 = clock_ns();
        for rep in reps { sink += each3(world); }
        if round == 1 { report("each3_read", n, clock_ns() - t0, n * reps); }
    }
    t0 = clock_ns();
    for rep in reps { each2_update(world); }
    report("each2_update", n, clock_ns() - t0, n * reps);

    // random access: read a position through a shuffled handle list
    var state: u64 = 88172645463325252;
    var i = n - 1;
    while i > 0 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17;
        let j = (state % ((i + 1) as u64)) as! i64;
        let swap = entities[i];
        entities[i] = entities[j];
        entities[j] = swap;
        i--;
    }
    t0 = clock_ns();
    for rep in reps { sink += walk_random(world, entities[..]); }
    report("random_read", n, clock_ns() - t0, n * reps);

    // change tracking: update a tenth of the entities, then drain the change records. Only this
    // world records changes: tracking costs a ring-buffer write per update, so the walks above run
    // on a world without it, as EnTT does until a listener connects.
    var tracked = make_world(n, n / 10);
    var tracked_entities: emden::Entity[..] = [..n];
    for i: i64 in n {
        let r = emden::spawn(tracked);
        tracked_entities.push(r.entity);
        assert(emden::insert(tracked, tracked.stores.position, r.entity, Position { i, 1 }) == emden::Status.Ok);
    }
    var p = Position { 0, 0 };
    var change_total: i64 = 0;
    let changed = n / 10;
    for rep in reps {
        var cursor = emden::changes(tracked.stores.position);
        let c0 = clock_ns();
        for k: i64 in changed {
            p.x = k;
            assert(emden::replace(tracked, tracked.stores.position, tracked_entities[k], p) == emden::Status.Ok);
        }
        var seen: i64 = 0;
        while true {
            let c = emden::next_change(tracked.stores.position, cursor);
            if c.status != emden::Status.Ok { break; }
            seen += c.change.entity.slot;
        }
        change_total += clock_ns() - c0;
        sink += seen;
    }
    report("change_track", n, change_total, changed * reps);
    if sink == 1.5 { print("unlikely ", sink); }
}

fn main() {
    let argv = args();
    if argv.len > 1 && argv[1] == "mem" {
        // benchmarks/run.py reads the peak resident size of this mode and subtracts the `mem0` baseline
        let n = 1000000;
        var world = make_world(n, 0);
        var last: u32 = 0;
        for i: i64 in n {
            last = emden::spawn(world, Bundle3 { Position { 1, 1 }, Velocity { 1, 2 }, Mass { 2 } }).entity.slot;
        }
        print("slot ", last);
        return;
    }
    if argv.len > 1 && argv[1] == "mem0" { print("baseline"); return; }
    for n in [10000, 100000, 1000000] { run(n); }
}
