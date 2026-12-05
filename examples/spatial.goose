import emden from "..";

// Find what is near a point with a spatial index, then remove the hit entities in bulk.
struct Position { x: i32, y: i32 }
struct Health { points: i32 }
struct Schema { position: emden::Store<Position>, health: emden::Store<Health> }
struct Unit { position: Position, health: Health }

fn weak(health: Health) -> bool { return health.points <= 1; }

fn main() {
    var world = emden::world<Schema>(1, 16) { Schema { emden::store<Position>(16, 16), emden::store<Health>(16, 16) } };
    var index = emden::spatial(64, 64, 8, 16);
    for i: i32 in 8 {
        let at = Position { i * 8, i * 8 % 24 };
        let unit = emden::spawn(world, Unit { at, Health { i % 3 } }).entity;
        emden::spatial_insert(index, unit, at.x, at.y);
    }
    var nearby = 0;
    var cursor = emden::spatial_near(index, 24, 0, 12);
    while true {
        let hit = emden::spatial_next(world, index, cursor);
        if hit.status != emden::Status.Ok { break; }
        nearby++;
    }
    print("Units within 12 of (24, 0): ", nearby);
    print("Weak units removed: ", emden::despawn_where(world, world.stores.health, weak));
    print("Units left: ", emden::entity_count(world));
}
