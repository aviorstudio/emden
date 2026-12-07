import emden from "aviorstudio/emden@v0.1.0";

struct Position { x: i32 }
struct Velocity { x: i32 }
struct MovementStores { position: emden::Store<Position>, velocity: emden::Store<Velocity> }
struct Body { position: Position, velocity: Velocity }

fn move(world: emden::World<MovementStores>&) {
    var query = emden::join(world, world.stores.position, world.stores.velocity);
    while true {
        let row = emden::next(world, query, world.stores.position, world.stores.velocity);
        if row.status == emden::Status.Done { break; }
        assert(row.status == emden::Status.Ok);
        var position = Position { 0 };
        var velocity = Velocity { 0 };
        assert(emden::read(world, world.stores.position, row.entity, position) == emden::Status.Ok);
        assert(emden::read(world, world.stores.velocity, row.entity, velocity) == emden::Status.Ok);
        position.x += velocity.x;
        assert(emden::replace(world, world.stores.position, row.entity, position) == emden::Status.Ok);
    }
}

fn main() {
    var world = emden::world<MovementStores>(1, 8) {
        MovementStores { emden::store<Position>(8, 8), emden::store<Velocity>(8, 4) }
    };
    let body = emden::spawn(world, Body { Position { 2 }, Velocity { 3 } });
    assert(body.status == emden::Status.Ok);
    move(world);
    move(world);

    var position = Position { 0 };
    assert(emden::read(world, world.stores.position, body.entity, position) == emden::Status.Ok);
    print("Position after two steps: ", position.x);
}
