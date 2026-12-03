namespace grid;

import emden from "../..";
import std;

let WIDTH = 6;
let HEIGHT = 4;
let UNIT_COUNT = 3;
let SCOUT = 0;

enum Action { Left, Right, Up, Down, Strike, Wait }
enum Result { Moved, Hit, Removed, Blocked, Missed, Waited, Finished }
enum Outcome { Playing, Victory, Defeat }

struct Cell { x: i32 = 0, y: i32 = 0 }
struct Health { value: i32 = 0 }
struct Unit { cell: Cell, health: Health }
struct Stores { cell: emden::Store<Cell>, health: emden::Store<Health> }
enum Edit { Despawn { entity: emden::Entity } }

struct Game {
    turn:  i32                       = 0,
    units: emden::Entity[UNIT_COUNT] = [emden::Entity { .. }; UNIT_COUNT],
    world: emden::World<Stores>,
    queue: emden::Queue<Edit>,
}

struct View {
    turn:    i32,
    outcome: Outcome,
    units:   Unit[UNIT_COUNT],
}

struct Report {
    result:  Result,
    target:  i32 = 0,
    counter: i32 = 0,
}

fn detail_world(owner: u64) -> emden::World<Stores> {
    return emden::world<Stores>(owner, UNIT_COUNT) {
        Stores { emden::store<Cell>(UNIT_COUNT, UNIT_COUNT), emden::store<Health>(UNIT_COUNT, UNIT_COUNT) }
    };
}

fn restart(game: Game&, fresh_owner: u64) {
    assert(emden::reset(game.world, fresh_owner) == emden::Status.Ok);
    game.turn = 0;
    detail_spawn(game);
}

fn detail_spawn(game: Game&) {
    let initial: Unit[UNIT_COUNT] = [
        Unit { Cell { 1, 1 }, Health { 6 } },
        Unit { Cell { 3, 1 }, Health { 2 } },
        Unit { Cell { 4, 2 }, Health { 2 } },
    ];
    for unit, index in initial {
        let spawned = emden::spawn(game.world, unit);
        assert(spawned.status == emden::Status.Ok);
        game.units[index] = spawned.entity;
    }
}

fn start(owner: u64) -> Game {
    var game = Game { world: detail_world(owner), queue: emden::queue<Edit>(UNIT_COUNT), .. };
    detail_spawn(game);
    return game;
}

fn detail_unit(game: const Game&, index: i32) -> Unit {
    let entity = game.units[index];
    var unit = Unit { Cell { .. }, Health { .. } };
    if emden::is_alive(game.world, entity) {
        assert(emden::read(game.world, game.world.stores.cell, entity, unit.cell) == emden::Status.Ok);
        assert(emden::read(game.world, game.world.stores.health, entity, unit.health) == emden::Status.Ok);
    }
    return unit;
}

fn view(game: const Game&) -> View {
    let units: Unit[UNIT_COUNT] = [detail_unit(game, 0), detail_unit(game, 1), detail_unit(game, 2)];
    let outcome = if units[SCOUT].health.value == 0 { Outcome.Defeat }
                  else if units[1].health.value == 0 && units[2].health.value == 0 { Outcome.Victory }
                  else { Outcome.Playing };
    return View { game.turn, outcome, units };
}

fn detail_adjacent(a: Cell, b: Cell) -> bool { return abs(a.x - b.x) + abs(a.y - b.y) == 1; }

fn detail_occupant(state: View, cell: Cell) -> i32 {
    for unit, index in state.units {
        if unit.health.value > 0 && unit.cell == cell { return index as! i32; }
    }
    return -1;
}

fn detail_move(game: Game&, state: View, action: Action) -> Report {
    var cell = state.units[SCOUT].cell;
    match action {
        Left => { cell.x--; }, Right => { cell.x++; }, Up => { cell.y--; }, Down => { cell.y++; },
        _ => { assert(false); },
    }
    if cell.x < 0 || cell.x >= WIDTH || cell.y < 0 || cell.y >= HEIGHT || detail_occupant(state, cell) >= 0 {
        return Report { result: Result.Blocked, .. };
    }
    assert(emden::replace(game.world, game.world.stores.cell, game.units[SCOUT], cell) == emden::Status.Ok);
    return Report { result: Result.Moved, .. };
}

fn detail_damage(game: Game&, index: i32, health: Health) -> bool {
    let entity = game.units[index];
    let remaining = health.value - 1;
    assert(emden::replace(game.world, game.world.stores.health, entity, Health { remaining }) == emden::Status.Ok);
    if remaining > 0 { return false; }
    assert(emden::enqueue(game.queue, Edit.Despawn { entity }) == emden::Status.Ok);
    return true;
}

fn detail_apply(world: emden::World<Stores>&, edit: Edit) -> emden::Outcome {
    return match edit { Despawn command => emden::Outcome { status: emden::despawn(world, command.entity), .. } };
}

fn detail_flush(game: Game&) {
    let results = emden::flush(game.world, game.queue, detail_apply);
    for result in results { assert(result.status == emden::Status.Ok); }
}

fn detail_strike(game: Game&, state: View) -> Report {
    for index: i32 in 1..UNIT_COUNT {
        let unit = state.units[index];
        if unit.health.value > 0 && detail_adjacent(state.units[SCOUT].cell, unit.cell) {
            let removed = detail_damage(game, index, unit.health);
            return Report { result: if removed { Result.Removed } else { Result.Hit }, target: index, .. };
        }
    }
    return Report { result: Result.Missed, .. };
}

fn step(game: Game&, action: Action) -> Report {
    let start = view(game);
    if start.outcome != Outcome.Playing { return Report { result: Result.Finished, .. }; }
    var report = match action {
        Strike => detail_strike(game, start),
        Wait => Report { result: Result.Waited, .. },
        _ => detail_move(game, start, action),
    };
    detail_flush(game);
    let after = view(game);
    for index: i32 in 1..UNIT_COUNT {
        let sentry = after.units[index];
        if sentry.health.value > 0 && detail_adjacent(after.units[SCOUT].cell, sentry.cell) {
            detail_damage(game, SCOUT, after.units[SCOUT].health);
            report.counter = index;
            break;
        }
    }
    detail_flush(game);
    game.turn++;
    return report;
}

fn glyph(state: View, col: i32, row: i32) -> u8 {
    return match detail_occupant(state, Cell { col, row }) { 0 => '@', 1 => 'A', 2 => 'B', _ => '.' };
}

fn board(state: View, output: u8[>..]&) {
    for row: i32 in HEIGHT {
        for col: i32 in WIDTH { output.push(glyph(state, col, row)); }
        output.push('\n');
    }
    format(output, "Scout HP ", state.units[SCOUT].health.value, " · turn ", state.turn, " · ", state.outcome, "\n");
}

fn detail_trace(game: Game&, action: Action, output: u8[>..]&) {
    let report = step(game, action);
    let state = view(game);
    format(output, "TURN ", state.turn, " ", action, " ", report.result, " ", report.target, " ", report.counter);
    for unit in state.units { format(output, " | ", unit.cell.x, ",", unit.cell.y, ",", unit.health.value); }
    format(output, " | ", state.outcome, "\n");
}

fn replay(owner: u64, output: u8[>..]&) {
    var game = start(owner);
    let moves: Action[7] = [Action.Right, Action.Strike, Action.Strike, Action.Right, Action.Down, Action.Strike, Action.Strike];
    for action in moves { detail_trace(game, action, output); }
    assert(view(game).outcome == Outcome.Victory);
}
