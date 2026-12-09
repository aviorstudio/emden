import emden from "..";

struct Position { x: i32 }
struct Speed { x: i32 }
struct Schema { position: emden::Store<Position>, speed: emden::Store<Speed> }
struct Bundle { position: Position, speed: Speed }
struct MixedBundle { position: Position, absent: Speed }

enum Edit {
    Spawn { position: i32, speed: i32 },
    Drop { entity: emden::Entity },
}

fn new_world(id: u64, slots: i64, speeds: i64, history: i64 = 0) -> emden::World<Schema> {
    return emden::world<Schema>(id, slots) { Schema {
        position: emden::store<Position>(slots, slots, history),
        speed:    emden::store<Speed>(slots, speeds),
    } };
}

fn apply(world: emden::World<Schema>&, edit: Edit) -> emden::Outcome {
    return match edit {
        Spawn value => emden::spawn(world, Bundle { Position { value.position }, Speed { value.speed } }),
        Drop value => emden::Outcome { status: emden::despawn(world, value.entity), .. },
    };
}

fn value(world: const emden::World<Schema>&, entity: emden::Entity, expected: i32) {
    var position = Position { 0 };
    assert(emden::read(world, world.stores.position, entity, position) == emden::Status.Ok);
    assert(position.x == expected);
}

fn exercise_identity() {
    var world = new_world(10, 3, 2);
    var other = new_world(20, 3, 2);
    let a = emden::spawn(world, Bundle { Position { 10 }, Speed { 1 } }).entity;
    let b = emden::spawn(world, Bundle { Position { 20 }, Speed { 2 } }).entity;
    let foreign = emden::spawn(other, Bundle { Position { 30 }, Speed { 3 } }).entity;
    assert(a.slot == foreign.slot && a.generation == foreign.generation);
    assert(emden::spawn(world, MixedBundle { Position { 1 }, Speed { 2 } }).status == emden::Status.InvalidBundle);
    assert(emden::entity_count(world) == 2 && emden::count(world.stores.position) == 2);
    assert(emden::replace(world, other.stores.position, a, Position { 40 }) == emden::Status.WrongWorld);
    assert(emden::remove(world, world.stores.position, foreign) == emden::Status.WrongWorld);
    assert(emden::despawn(world, a) == emden::Status.Ok);
    assert(emden::despawn(world, a) == emden::Status.StaleEntity);
    assert(emden::count(world.stores.position) == 1 && emden::count(world.stores.speed) == 1);
    value(world, b, 20);
    value(other, foreign, 30);
    let reused = emden::spawn(world).entity;
    assert(reused.slot == a.slot && reused.generation != a.generation);
    var copy_out = Position { -1 };
    assert(emden::read(world, world.stores.position, a, copy_out) == emden::Status.StaleEntity && copy_out.x == -1);
    assert(emden::insert(world, world.stores.position, reused, Position { 70 }) == emden::Status.Ok);
    assert(emden::insert(world, world.stores.position, reused, Position { 71 }) == emden::Status.AlreadyPresent);
    assert(emden::replace(world, world.stores.position, reused, Position { 72 }) == emden::Status.Ok);
    value(world, reused, 72);
    assert(emden::remove(world, world.stores.position, reused) == emden::Status.Ok);
    assert(emden::replace(world, world.stores.position, reused, Position { 73 }) == emden::Status.Missing);
    assert(emden::reset(world, 10) == emden::Status.WrongWorld);
    assert(emden::reset(world, 30) == emden::Status.Ok);
    assert(emden::entity_count(world) == 0 && emden::count(world.stores.speed) == 0);
    assert(emden::entity_status(world, b) == emden::Status.WrongWorld);
    value(world, emden::spawn(world, Bundle { Position { 50 }, Speed { 5 } }).entity, 50);
}

fn exercise_queries() {
    var world = new_world(10, 4, 1);
    var other = new_world(20, 4, 1);
    let excluded = emden::spawn(world).entity;
    assert(emden::insert(world, world.stores.position, excluded, Position { 99 }) == emden::Status.Ok);
    let included = emden::spawn(world, Bundle { Position { 10 }, Speed { 1 } }).entity;
    var joined = emden::join(world, world.stores.position, world.stores.speed);
    let result = emden::next(world, joined, world.stores.position, world.stores.speed);
    assert(result.status == emden::Status.Ok && result.entity == included);
    assert(emden::replace(world, world.stores.position, included, Position { 11 }) == emden::Status.Ok);
    assert(emden::next(world, joined, world.stores.position, world.stores.speed).status == emden::Status.Done);
    assert(emden::next(world, joined, world.stores.position).status == emden::Status.WrongQuery);
    assert(emden::next(world, joined, world.stores.position, other.stores.speed).status == emden::Status.WrongWorld);
    var foreign_join = emden::join(world, world.stores.position, other.stores.speed);
    assert(emden::next(world, foreign_join, world.stores.position, world.stores.speed).status == emden::Status.WrongWorld);
    var current = emden::query(world, world.stores.position);
    assert(emden::next(world, current, world.stores.speed).status == emden::Status.WrongQuery);
    assert(emden::remove(world, world.stores.position, included) == emden::Status.Ok);
    assert(emden::next(world, current, world.stores.position).status == emden::Status.Invalidated);
}

struct Label { index: i32 }
struct SearchSchema {
    position: emden::Store<Position>,
    speed:    emden::Store<Speed>,
    label:    emden::Store<Label>,
    visible:  emden::Store<bool>,
    hidden:   emden::Store<bool>,
}
struct Projection { position: Position, speed: Speed, label: Label }
struct Filters { visible: emden::Presence, hidden: emden::Presence }
struct MissingFilter { absent: emden::Presence }

fn exercise_selection() {
    var world = emden::world<SearchSchema>(10, 4) {
        SearchSchema { emden::store<Position>(4, 4), emden::store<Speed>(4, 4), emden::store<Label>(4, 4),
            emden::store<bool>(4, 4), emden::store<bool>(4, 4) }
    };
    let expected = Projection { Position { 10 }, Speed { 2 }, Label { 1 } };
    let matches = emden::spawn(world, expected).entity;
    let excluded = emden::spawn(world, expected).entity;
    emden::spawn(world, expected);
    emden::spawn(world, Bundle { Position { 30 }, Speed { 3 } });
    assert(emden::insert(world, world.stores.visible, matches, true) == emden::Status.Ok);
    assert(emden::insert(world, world.stores.visible, excluded, true) == emden::Status.Ok);
    assert(emden::insert(world, world.stores.hidden, excluded, true) == emden::Status.Ok);

    var selected = emden::select<Projection>(world, Filters { emden::Presence.With, emden::Presence.Without });
    var result = Projection { Position { -1 }, Speed { -1 }, Label { -1 } };
    let match_result = emden::next(world, selected, result);
    assert(match_result.status == emden::Status.Ok && match_result.entity == matches && result == expected);
    assert(emden::next(world, selected, result).status == emden::Status.Done && result == expected);
    var unfiltered = emden::select<Projection>(world);
    var count = 0;
    while emden::next(world, unfiltered, result).status == emden::Status.Ok { count++; }
    assert(count == 3);
    var invalid = emden::select<Projection>(world, MissingFilter { emden::Presence.Without });
    assert(emden::next(world, invalid, result).status == emden::Status.WrongQuery);
    assert(emden::despawn(world, matches) == emden::Status.Ok);
    assert(emden::next(world, selected, result).status == emden::Status.Invalidated);
    assert(emden::reset(world, 11) == emden::Status.Ok);
    assert(emden::next(world, unfiltered, result).status == emden::Status.WrongWorld);
}

fn exercise_changes() {
    var world = new_world(10, 1, 1, 3);
    var live = emden::changes(world.stores.position);
    var slow = live;
    var disabled = emden::changes(world.stores.speed);
    assert(emden::next_change(world.stores.position, live).status == emden::Status.Done);
    assert(emden::next_change(world.stores.speed, live).status == emden::Status.WrongQuery);
    assert(emden::next_change(world.stores.speed, disabled).status == emden::Status.ChangeTrackingDisabled);

    let entity = emden::spawn(world, Bundle { Position { 10 }, Speed { 1 } }).entity;
    assert(emden::insert(world, world.stores.position, entity, Position { 99 }) == emden::Status.AlreadyPresent);
    assert(emden::spawn(world, Bundle { Position { 20 }, Speed { 1 } }).status == emden::Status.Capacity);
    assert(emden::replace(world, world.stores.position, entity, Position { 11 }) == emden::Status.Ok);
    assert(emden::despawn(world, entity) == emden::Status.Ok);
    for kind in [emden::ChangeKind.Added, emden::ChangeKind.Updated, emden::ChangeKind.Removed] {
        let record = emden::next_change(world.stores.position, live);
        assert(record.status == emden::Status.Ok && record.change == emden::Change { kind, entity });
    }
    assert(emden::next_change(world.stores.position, live).status == emden::Status.Done);

    let replacement = emden::spawn(world).entity;
    assert(replacement.slot == entity.slot && replacement != entity);
    assert(emden::insert(world, world.stores.position, replacement, Position { 30 }) == emden::Status.Ok);
    assert(emden::remove(world, world.stores.position, replacement) == emden::Status.Ok);
    assert(emden::next_change(world.stores.position, slow).status == emden::Status.ChangesLost);
    var retained = emden::changes(world.stores.position, emden::ChangeStart.Oldest);
    assert(emden::next_change(world.stores.position, retained).change == emden::Change { emden::ChangeKind.Removed, entity });
    assert(emden::next_change(world.stores.position, retained).change == emden::Change { emden::ChangeKind.Added, replacement });
    assert(emden::next_change(world.stores.position, retained).change == emden::Change { emden::ChangeKind.Removed, replacement });
    assert(emden::reset(world, 11) == emden::Status.Ok);
    assert(emden::next_change(world.stores.position, retained).status == emden::Status.WrongWorld);
}

fn popped(item: emden::Dequeued<i32>) -> i32 {
    return match item { Item entry => entry.value, Empty => -1 };
}

fn exercise_queue() {
    var world = new_world(10, 3, 1);
    let original = emden::spawn(world, Bundle { Position { 10 }, Speed { 1 } }).entity;
    var queue = emden::queue<Edit>(3);
    assert(emden::enqueue(queue, Edit.Spawn { 20, 2 }) == emden::Status.Ok);
    assert(emden::enqueue(queue, Edit.Drop { original }) == emden::Status.Ok);
    assert(emden::enqueue(queue, Edit.Spawn { 30, 3 }) == emden::Status.Ok);
    assert(emden::enqueue(queue, Edit.Drop { original }) == emden::Status.Capacity);
    assert(emden::count(queue) == 3 && emden::entity_count(world) == 1);
    let results = emden::flush(world, queue, apply);
    assert(results.len == 3);
    assert(results[0].status == emden::Status.Capacity);
    assert(results[1].status == emden::Status.Ok);
    assert(results[2].status == emden::Status.Ok);
    assert(emden::count(queue) == 0 && emden::entity_count(world) == 1);
    assert(emden::count(world.stores.position) == 1 && emden::count(world.stores.speed) == 1);
    assert(emden::entity_status(world, original) == emden::Status.StaleEntity);
    value(world, results[2].entity, 30);
    var wrap = emden::queue<i32>(2);
    assert(emden::enqueue(wrap, 1) == emden::Status.Ok);
    assert(emden::enqueue(wrap, 2) == emden::Status.Ok);
    assert(popped(emden::dequeue(wrap)) == 1);
    assert(emden::enqueue(wrap, 3) == emden::Status.Ok);
    assert(popped(emden::dequeue(wrap)) == 2 && popped(emden::dequeue(wrap)) == 3);
    assert(popped(emden::dequeue(wrap)) == -1);
    var zero = emden::queue<i32>(0);
    assert(emden::enqueue(zero, 1) == emden::Status.Capacity && popped(emden::dequeue(zero)) == -1);
}

fn low_position(position: Position) -> bool { return position.x < 50; }

fn exercise_spatial() {
    var world = new_world(10, 64, 64);
    var grid = emden::spatial(100, 60, 10, 64);
    var found: emden::Entity[..] = [..64];
    var cells: emden::Entity[..] = [..64];
    for i: i32 in 40 {
        let e = emden::spawn(world, Bundle { Position { i * 2 + 1 }, Speed { i } }).entity;
        assert(emden::spatial_insert(grid, e, i * 2 + 1, i % 5 * 10) == emden::Status.Ok);
        cells.push(e);
    }
    assert(emden::spatial_count(grid) == 40);
    // A rectangle returns exactly the entries inside it, boundaries included.
    var area = emden::spatial_area(grid, 10, 10, 20, 20);
    var inside = 0;
    while true {
        let hit = emden::spatial_next(world, grid, area);
        if hit.status != emden::Status.Ok { assert(hit.status == emden::Status.Done); break; }
        assert(hit.x >= 10 && hit.x <= 20 && hit.y >= 10 && hit.y <= 20);
        inside++;
    }
    var expected = 0;
    for i: i32 in 40 { let x = i * 2 + 1; let y = i % 5 * 10; if x >= 10 && x <= 20 && y >= 10 && y <= 20 { expected++; } }
    assert(inside == expected && inside > 0);
    // Radius search is exact, not just per cell.
    var near = emden::spatial_near(grid, 21, 20, 5);
    var close = 0;
    while true {
        let hit = emden::spatial_next(world, grid, near);
        if hit.status != emden::Status.Ok { break; }
        let dx = hit.x - 21;
        let dy = hit.y - 20;
        assert(dx * dx + dy * dy <= 25);
        close++;
    }
    var brute = 0;
    for i: i32 in 40 { let dx = i * 2 + 1 - 21; let dy = i % 5 * 10 - 20; if dx * dx + dy * dy <= 25 { brute++; } }
    assert(close == brute);
    // Entity at a position, and the walk survives despawns of entities it has yet to reach.
    let target = emden::spatial_at(world, grid, 1, 0);
    assert(target.status == emden::Status.Ok && target.entity == cells[0]);
    assert(emden::spatial_at(world, grid, 2, 0).status == emden::Status.Missing);
    var wide = emden::spatial_area(grid, 0, 0, 99, 59);
    let first = emden::spatial_next(world, grid, wide);
    assert(first.status == emden::Status.Ok);
    assert(emden::despawn(world, cells[1]) == emden::Status.Ok);
    assert(emden::despawn(world, cells[7]) == emden::Status.Ok);
    var seen = 1;
    while true {
        let hit = emden::spatial_next(world, grid, wide);
        if hit.status != emden::Status.Ok { assert(hit.status == emden::Status.Done); break; }
        assert(emden::is_alive(world, hit.entity));
        seen++;
    }
    assert(seen >= 37 && seen <= 38);
    // Changing the index invalidates a walk in progress; positions outside clamp to the edge cells.
    var stale = emden::spatial_area(grid, 0, 0, 99, 59);
    emden::spatial_clear(grid);
    assert(emden::spatial_next(world, grid, stale).status == emden::Status.Invalidated);
    assert(emden::spatial_count(grid) == 0);
    assert(emden::spatial_insert(grid, cells[0], -50, 900) == emden::Status.Ok);
    assert(emden::spatial_at(world, grid, -50, 900).status == emden::Status.Ok);
    assert(emden::spatial_at(world, grid, 0, 0).status == emden::Status.Missing);
    var tiny = emden::spatial(10, 10, 5, 1);
    assert(emden::spatial_insert(tiny, cells[0], 1, 1) == emden::Status.Ok);
    assert(emden::spatial_insert(tiny, cells[0], 2, 2) == emden::Status.Capacity);
    var other = new_world(20, 2, 2);
    assert(emden::spatial_at(other, tiny, 1, 1).status == emden::Status.WrongWorld);
}

fn exercise_bulk() {
    var world = new_world(10, 20, 20);
    var other = new_world(11, 20, 20);
    var ids: emden::Entity[..] = [..20];
    for i: i32 in 12 { ids.push(emden::spawn(world, Bundle { Position { i * 10 }, Speed { i } }).entity); }
    let bare = emden::spawn(world).entity;
    var snapshot: emden::Entity[..] = [..20];
    assert(emden::collect(world, world.stores.position, snapshot) == emden::Status.Ok && snapshot.len == 12);
    assert(emden::collect(other, world.stores.position, snapshot) == emden::Status.WrongWorld);
    var small: emden::Entity[..] = [..5];
    assert(emden::collect(world, world.stores.position, small) == emden::Status.Capacity && small.len == 5);
    // Structural changes while walking a snapshot are fine.
    var spawned = 0;
    for entity in snapshot {
        if !emden::is_alive(world, entity) { continue; }
        var p = Position { 0 };
        assert(emden::read(world, world.stores.position, entity, p) == emden::Status.Ok);
        if p.x % 20 == 0 { assert(emden::despawn(world, entity) == emden::Status.Ok); }
        else { assert(emden::spawn(world, Bundle { Position { p.x + 1 }, Speed { 0 } }).status == emden::Status.Ok); spawned++; }
    }
    assert(spawned == 6 && emden::count(world.stores.position) == 12);
    // Bulk removal by predicate keeps every other component store consistent.
    let removed = emden::despawn_where(world, world.stores.position, low_position);
    assert(removed == 4 && emden::count(world.stores.position) == 8);
    var rest = Position { 0 };
    var cursor = emden::query(world, world.stores.position);
    while true {
        let o = emden::next(world, cursor, world.stores.position);
        if o.status != emden::Status.Ok { break; }
        assert(emden::read(world, world.stores.position, o.entity, rest) == emden::Status.Ok && rest.x >= 50);
    }
    assert(emden::count(world.stores.speed) == 8);
    // The originals that survived (50 to 110 not on a 20 boundary) are despawned from the list; stale ones are skipped.
    assert(emden::despawn_many(world, ids[..]) == 4);
    assert(emden::despawn_all(world, world.stores.position) == 4);
    assert(emden::count(world.stores.position) == 0 && emden::count(world.stores.speed) == 0);
    assert(emden::is_alive(world, bare) && emden::entity_count(world) == 1);
    assert(emden::despawn_all(other, world.stores.position) == 0);
    assert(emden::despawn_many(world, ids[..]) == 0);
    // Slots recycle after a bulk removal and old handles stay stale.
    let again = emden::spawn(world, Bundle { Position { 1 }, Speed { 1 } });
    assert(again.status == emden::Status.Ok && emden::entity_status(world, ids[0]) == emden::Status.StaleEntity);
}

struct Model { entity: emden::Entity = emden::Entity { .. }, alive: bool = false, present: bool = false, position: i32 = 0 }

fn exercise_model() {
    var world = new_world(99, 24, 24);
    var model: Model[24] = [Model { .. }; 24];
    var seed:  u64       = 59;
    for step in 3000 {
        seed = seed * 48271 % 2147483647;
        let index = seed % 24;
        let entry .= model[index];
        if !entry.alive {
            entry.entity = emden::spawn(world).entity;
            assert(emden::is_alive(world, entry.entity));
            entry.alive = true;
        } else if seed % 7 == 0 {
            assert(emden::despawn(world, entry.entity) == emden::Status.Ok);
            entry.alive = false;
            entry.present = false;
        } else if seed % 7 == 1 && entry.present {
            assert(emden::remove(world, world.stores.position, entry.entity) == emden::Status.Ok);
            entry.present = false;
        } else {
            let component = Position { step as! i32 };
            if !entry.present {
                assert(emden::insert(world, world.stores.position, entry.entity, component) == emden::Status.Ok);
            } else {
                assert(emden::replace(world, world.stores.position, entry.entity, component) == emden::Status.Ok);
            }
            entry.position = component.x;
            entry.present = true;
        }
        var alive = 0;
        var positioned = 0;
        for reference in model {
            if !reference.alive { continue; }
            alive++;
            var observed = Position { 0 };
            let status = emden::read(world, world.stores.position, reference.entity, observed);
            if reference.present {
                assert(status == emden::Status.Ok && observed.x == reference.position);
                positioned++;
            } else { assert(status == emden::Status.Missing); }
        }
        assert(emden::entity_count(world) == alive && emden::count(world.stores.position) == positioned);
    }
}

struct WalkSchema { position: emden::Store<Position>, speed: emden::Store<Speed>, label: emden::Store<Label> }

fn exercise_each() {
    var world = emden::world<WalkSchema>(10, 8) {
        WalkSchema { emden::store<Position>(8, 8, 16), emden::store<Speed>(8, 3), emden::store<Label>(8, 8) }
    };
    var other = emden::world<WalkSchema>(20, 8) {
        WalkSchema { emden::store<Position>(8, 8), emden::store<Speed>(8, 8), emden::store<Label>(8, 8) }
    };
    var all: emden::Entity[..8] = [];
    for i: i32 in 6 {
        let entity = emden::spawn(world).entity;
        all.push(entity);
        assert(emden::insert(world, world.stores.position, entity, Position { i * 10 }) == emden::Status.Ok);
        if i % 2 == 0 { assert(emden::insert(world, world.stores.speed, entity, Speed { i + 1 }) == emden::Status.Ok); }
        if i < 4 { assert(emden::insert(world, world.stores.label, entity, Label { i }) == emden::Status.Ok); }
    }
    // one store: every holder is visited once and writes land in the store
    var visited = 0;
    var total = 0;
    emden::each(world, world.stores.label) { label => visited++; total += label.index; label.index += 100; };
    assert(visited == 4 && total == 6);
    value_label(world, all[3], 103);
    // two stores: the shorter store drives, both orders give the same pairs
    var pairs = 0;
    var sum = 0;
    emden::each(world, world.stores.position, world.stores.speed) { position, speed => pairs++; sum += position.x * 100 + speed.x; };
    assert(pairs == 3 && sum == 1 + 2000 + 3 + 4000 + 5 + 0 + 0);
    pairs = 0;
    sum = 0;
    emden::each(world, world.stores.speed, world.stores.position) { speed, position => pairs++; sum += position.x * 100 + speed.x; };
    assert(pairs == 3 && sum == 1 + 2000 + 3 + 4000 + 5 + 0 + 0);
    // three stores: only the entities that hold all of them
    pairs = 0;
    sum = 0;
    emden::each(world, world.stores.position, world.stores.speed, world.stores.label) { position, speed, label => pairs++; sum += position.x + speed.x * 1000 + label.index; };
    assert(pairs == 2);
    assert(sum == (0 + 1000 + 100) + (20 + 3000 + 102));
    var cursor = emden::changes(world.stores.position);
    emden::each(world, world.stores.label, world.stores.position, world.stores.speed) { label, position, speed => position.x += 1; };
    var read = Position { 0 };
    assert(emden::read(world, world.stores.position, all[2], read) == emden::Status.Ok && read.x == 21);
    assert(emden::read(world, world.stores.position, all[1], read) == emden::Status.Ok && read.x == 10);
    // a block that writes counts as an update for stores that track changes
    var seen = 0;
    while true {
        let record = emden::next_change(world.stores.position, cursor);
        if record.status != emden::Status.Ok { break; }
        if record.change.kind == emden::ChangeKind.Updated && (record.change.entity == all[0] || record.change.entity == all[2]) { seen++; }
    }
    assert(seen == 2);
    // a store of another world visits nothing
    visited = 0;
    emden::each(world, other.stores.position) { position => visited++; };
    emden::each(world, world.stores.position, other.stores.speed) { position, speed => visited++; };
    assert(visited == 0);
    // an empty store ends the walk at once
    assert(emden::despawn_all(world, world.stores.speed) == 3);
    emden::each(world, world.stores.position, world.stores.speed) { position, speed => visited++; };
    assert(visited == 0);
}

// Aligned stores walk linearly; shuffled stores walk through lookups; `pack` aligns them again. All three visit the same
// pairs, in the order of the first store's rows when aligned.
fn exercise_pack() {
    var world = emden::world<WalkSchema>(30, 64) {
        WalkSchema { emden::store<Position>(64, 64), emden::store<Speed>(64, 64), emden::store<Label>(64, 64) }
    };
    var all: emden::Entity[..64] = [];
    for i: i32 in 40 {
        let entity = emden::spawn(world).entity;
        all.push(entity);
        assert(emden::insert(world, world.stores.position, entity, Position { i }) == emden::Status.Ok);
        assert(emden::insert(world, world.stores.speed, entity, Speed { 1000 + i }) == emden::Status.Ok);
    }
    var pairs = 0;
    var sum = 0;
    var order = 0;
    emden::each(world, world.stores.position, world.stores.speed) { position, speed => pairs++; sum += position.x + speed.x; order += position.x * pairs; };
    let aligned_order = order;
    assert(pairs == 40 && sum == 780 + 40000 + 780);
    // removals from one store shuffle its rows against the other
    for i in 0..40 {
        if i % 3 == 0 { assert(emden::despawn(world, all[i]) == emden::Status.Ok); }
    }
    for i in 0..40 {
        if i % 3 == 1 { assert(emden::remove(world, world.stores.speed, all[i]) == emden::Status.Ok); }
    }
    var expected = 0;
    var expected_pairs = 0;
    for i: i32 in 40 {
        if i % 3 == 2 { expected += i + 1000 + i; expected_pairs++; }
    }
    pairs = 0;
    sum = 0;
    emden::each(world, world.stores.position, world.stores.speed) { position, speed => pairs++; sum += position.x + speed.x; };
    assert(pairs == expected_pairs && sum == expected);
    assert(emden::pack(world, world.stores.position, world.stores.speed));
    pairs = 0;
    sum = 0;
    emden::each(world, world.stores.position, world.stores.speed) { position, speed => pairs++; sum += position.x + speed.x; };
    assert(pairs == expected_pairs && sum == expected);
    pairs = 0;
    emden::each(world, world.stores.speed, world.stores.position) { speed, position => pairs++; };
    assert(pairs == expected_pairs);
    // an entity in only one store: pack still keeps every lookup right
    let extra = emden::spawn(world).entity;
    assert(emden::insert(world, world.stores.speed, extra, Speed { 7 }) == emden::Status.Ok);
    assert(!emden::pack(world, world.stores.position, world.stores.speed));
    pairs = 0;
    sum = 0;
    emden::each(world, world.stores.position, world.stores.speed) { position, speed => pairs++; sum += position.x + speed.x; };
    assert(pairs == expected_pairs && sum == expected);
    var value = Speed { 0 };
    assert(emden::read(world, world.stores.speed, extra, value) == emden::Status.Ok && value.x == 7);
    assert(aligned_order != 0);
}

fn value_label(world: const emden::World<WalkSchema>&, entity: emden::Entity, expected: i32) {
    var label = Label { 0 };
    assert(emden::read(world, world.stores.label, entity, label) == emden::Status.Ok);
    assert(label.index == expected);
}

fn main() {
    exercise_identity();
    exercise_queries();
    exercise_selection();
    exercise_changes();
    exercise_queue();
    exercise_spatial();
    exercise_bulk();
    exercise_each();
    exercise_pack();
    exercise_model();
    print("Emden core, query, FIFO, spatial, bulk, and model checks passed");
}
