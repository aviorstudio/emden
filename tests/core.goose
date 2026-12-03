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

fn new_world(id: u64, slots: i64, speeds: i64) -> emden::World<Schema> {
    return emden::world<Schema>(id, slots) { Schema {
        position: emden::store<Position>(slots, slots),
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

fn main() {
    exercise_identity();
    exercise_queries();
    exercise_queue();
    exercise_model();
    print("Emden core, query, FIFO, and model checks passed");
}
