import emden from "..";
import os;

let COUNT = 8192;
let PASSES = 100;

struct Position { x: i32 }
struct Velocity { x: i32 }
struct Columns { position: emden::Store<Position>, velocity: emden::Store<Velocity> }

fn main() {
    var world = emden::world<Columns>(1, COUNT) {
        Columns { emden::store<Position>(COUNT, COUNT), emden::store<Velocity>(COUNT, COUNT / 2) }
    };
    var entities:    emden::Entity[..COUNT] = [];
    var coordinates: i32[..COUNT]           = [];
    var moving:      i32[..COUNT / 2]       = [];
    for index: i32 in COUNT {
        let result = emden::spawn(world);
        assert(result.status == emden::Status.Ok);
        entities.push(result.entity);
        coordinates.push(index);
        assert(emden::insert(world, world.stores.position, result.entity, Position { index }) == emden::Status.Ok);
        if index % 2 == 0 {
            moving.push(index);
            assert(emden::insert(world, world.stores.velocity, result.entity, Velocity { 1 }) == emden::Status.Ok);
        }
    }
    let direct_start = clock_ns();
    var direct: i64 = 0;
    for pass in PASSES { for index in moving { direct += coordinates[index]; } }
    let direct_ns = clock_ns() - direct_start;

    let join_start = clock_ns();
    var joined: i64 = 0;
    for pass in PASSES {
        var query = emden::join(world, world.stores.position, world.stores.velocity);
        var position = Position { 0 };
        while true {
            let row = emden::next(world, query, world.stores.position, world.stores.velocity);
            if row.status == emden::Status.Done { break; }
            assert(row.status == emden::Status.Ok);
            assert(emden::read(world, world.stores.position, row.entity, position) == emden::Status.Ok);
            joined += position.x;
        }
    }
    let join_ns = clock_ns() - join_start;

    let churn_start = clock_ns();
    for index in moving {
        let previous = entities[index];
        assert(emden::despawn(world, previous) == emden::Status.Ok);
        let next = emden::spawn(world);
        assert(next.status == emden::Status.Ok && next.entity.slot == previous.slot && !emden::is_alive(world, previous));
        assert(emden::insert(world, world.stores.position, next.entity, Position { index }) == emden::Status.Ok);
        assert(emden::insert(world, world.stores.velocity, next.entity, Velocity { 1 }) == emden::Status.Ok);
    }
    let churn_ns = clock_ns() - churn_start;
    assert(direct == joined && emden::entity_count(world) == COUNT && emden::count(world.stores.velocity) == moving.len);
    print("Checksum ", joined, " over ", PASSES, " passes");
    print("Direct indexed loop: ", direct_ns, " ns");
    print("Emden join and checked reads: ", join_ns, " ns");
    print("Emden despawn, reuse and reinsert (", moving.len, " entities): ", churn_ns, " ns");
}
