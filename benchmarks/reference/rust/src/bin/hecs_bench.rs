use hecs::{Entity, World};
use std::time::Instant;

#[derive(Clone, Copy)]
struct Position { x: f32, y: f32 }
#[derive(Clone, Copy)]
struct Velocity { x: f32, y: f32 }
#[derive(Clone, Copy)]
struct Mass { value: f32 }

fn report(name: &str, n: i64, ns: u128, ops: i64) {
    println!("R {} {} {}", name, n, ns as f64 / ops as f64);
}

fn run(n: i64) {
    let reps = if 3_000_000 / n < 3 { 3 } else { 3_000_000 / n };
    let mut world = World::new();
    let mut entities: Vec<Entity> = Vec::with_capacity(n as usize);
    let mut sink = 0.0f64;

    let mut total = 0u128;
    for _ in 0..reps {
        world.clear();
        let t = Instant::now();
        for _ in 0..n { sink += world.spawn(()).id() as f64; }
        total += t.elapsed().as_nanos();
    }
    report("create_empty", n, total, n * reps);
    total = 0;
    for _ in 0..reps {
        world.clear();
        let t = Instant::now();
        for _ in 0..n {
            sink += world.spawn((Position { x: 1.0, y: 1.0 }, Velocity { x: 1.0, y: 2.0 }, Mass { value: 2.0 })).id() as f64;
        }
        total += t.elapsed().as_nanos();
    }
    report("create_bundle3", n, total, n * reps);

    let fill = |world: &mut World, entities: &mut Vec<Entity>| {
        entities.clear();
        for i in 0..n {
            entities.push(world.spawn((Position { x: i as f32, y: 1.0 }, Velocity { x: 1.0, y: 2.0 }, Mass { value: 2.0 })));
        }
    };
    total = 0;
    for _ in 0..reps {
        world.clear();
        fill(&mut world, &mut entities);
        let t = Instant::now();
        for &e in &entities { world.despawn(e).unwrap(); }
        total += t.elapsed().as_nanos();
    }
    report("destroy3", n, total, n * reps);

    let (mut add_total, mut remove_total) = (0u128, 0u128);
    for _ in 0..reps {
        world.clear();
        entities.clear();
        for i in 0..n { entities.push(world.spawn((Position { x: i as f32, y: 1.0 },))); }
        let t0 = Instant::now();
        for &e in &entities { world.insert_one(e, Velocity { x: 1.0, y: 2.0 }).unwrap(); }
        let t1 = Instant::now();
        for &e in &entities { world.remove_one::<Velocity>(e).unwrap(); }
        let t2 = Instant::now();
        add_total += (t1 - t0).as_nanos();
        remove_total += (t2 - t1).as_nanos();
    }
    report("add_component", n, add_total, n * reps);
    report("remove_component", n, remove_total, n * reps);

    world.clear();
    fill(&mut world, &mut entities);
    for round in 0..2 {
        let t = Instant::now();
        for _ in 0..reps { for (p,) in world.query::<(&Position,)>().iter() { sink += p.x as f64; } }
        if round == 1 { report("iter1_read", n, t.elapsed().as_nanos(), n * reps); }
        let t = Instant::now();
        for _ in 0..reps { for (p, v) in world.query::<(&Position, &Velocity)>().iter() { sink += (p.x + v.x) as f64; } }
        if round == 1 { report("iter2_read", n, t.elapsed().as_nanos(), n * reps); }
        let t = Instant::now();
        for _ in 0..reps { for (p, v, m) in world.query::<(&Position, &Velocity, &Mass)>().iter() { sink += (p.x + v.x + m.value) as f64; } }
        if round == 1 { report("iter3_read", n, t.elapsed().as_nanos(), n * reps); }
    }
    let t = Instant::now();
    for _ in 0..reps {
        for (p, v) in world.query_mut::<(&mut Position, &Velocity)>() { p.x += v.x; p.y += v.y; }
    }
    report("iter2_update", n, t.elapsed().as_nanos(), n * reps);

    let mut state: u64 = 88172645463325252;
    let mut i = n - 1;
    while i > 0 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17;
        let j = (state % (i + 1) as u64) as usize;
        entities.swap(i as usize, j);
        i -= 1;
    }
    let t = Instant::now();
    for _ in 0..reps { for &e in &entities { sink += world.get::<&Position>(e).unwrap().x as f64; } }
    report("random_read", n, t.elapsed().as_nanos(), n * reps);
    // hecs has no change detection, so it reports no change_track line.
    if sink == 1.5 { println!("unlikely {}", sink); }
}

fn main() {
    let arg = std::env::args().nth(1);
    match arg.as_deref() {
        Some("mem") => {
            let mut world = World::new();
            let mut last = 0;
            for _ in 0..1_000_000 {
                last = world.spawn((Position { x: 1.0, y: 1.0 }, Velocity { x: 1.0, y: 2.0 }, Mass { value: 2.0 })).id();
            }
            println!("slot {}", last);
        }
        Some("mem0") => println!("baseline"),
        _ => for n in [10_000, 100_000, 1_000_000] { run(n); },
    }
}
