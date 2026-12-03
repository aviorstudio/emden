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
struct Identity { index: i32 }
struct SpawnUnit { cell: Cell, health: Health, identity: Identity }
struct Position { cell: Cell, identity: Identity }
struct SentryFilter { health: emden::Presence, scout: emden::Presence }
struct Stores {
    cell:     emden::Store<Cell>,
    health:   emden::Store<Health>,
    identity: emden::Store<Identity>,
    scout:    emden::Store<bool>,
}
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

struct ViewSync {
    view:          View,
    detail_cells:  emden::ChangeCursor,
    detail_health: emden::ChangeCursor,
}

struct Report {
    result:  Result,
    target:  i32 = 0,
    counter: i32 = 0,
}

fn detail_world(owner: u64) -> emden::World<Stores> {
    return emden::world<Stores>(owner, UNIT_COUNT) {
        Stores {
            emden::store<Cell>(UNIT_COUNT, UNIT_COUNT, 4 * UNIT_COUNT),
            emden::store<Health>(UNIT_COUNT, UNIT_COUNT, 4 * UNIT_COUNT),
            emden::store<Identity>(UNIT_COUNT, UNIT_COUNT),
            emden::store<bool>(UNIT_COUNT, 1),
        }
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
        let spawned = emden::spawn(game.world, SpawnUnit { unit.cell, unit.health, Identity { index as! i32 } });
        assert(spawned.status == emden::Status.Ok);
        game.units[index] = spawned.entity;
    }
    assert(emden::insert(game.world, game.world.stores.scout, game.units[SCOUT], true) == emden::Status.Ok);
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

fn detail_view(turn: i32, units: Unit[UNIT_COUNT]) -> View {
    let outcome = if units[SCOUT].health.value == 0 { Outcome.Defeat }
                  else if units[1].health.value == 0 && units[2].health.value == 0 { Outcome.Victory }
                  else { Outcome.Playing };
    return View { turn, outcome, units };
}

fn view(game: const Game&) -> View {
    var units: Unit[UNIT_COUNT] = [Unit { Cell { .. }, Health { .. } }; UNIT_COUNT];
    var selected = emden::select<SpawnUnit>(game.world);
    var unit = SpawnUnit { Cell { .. }, Health { .. }, Identity { 0 } };
    while emden::next(game.world, selected, unit).status == emden::Status.Ok {
        units[unit.identity.index] = Unit { unit.cell, unit.health };
    }
    return detail_view(game.turn, units);
}

fn view_sync(game: const Game&) -> ViewSync {
    return ViewSync { view(game), emden::changes(game.world.stores.cell), emden::changes(game.world.stores.health) };
}

fn detail_changed<T>(game: const Game&, store: const emden::Store<T>&, cursor: emden::ChangeCursor&, changed: bool[UNIT_COUNT]&) -> bool {
    loop {
        let result = emden::next_change(store, cursor);
        if result.status == emden::Status.Done { return true; }
        if result.status != emden::Status.Ok { return false; }
        for entity, index in game.units {
            if entity == result.change.entity { changed[index] = true; break; }
        }
    }
}

fn sync_view(game: const Game&, cached: ViewSync&) -> bool[UNIT_COUNT] {
    var changed = [false; UNIT_COUNT];
    if !detail_changed(game, game.world.stores.cell, cached.detail_cells, changed)
        || !detail_changed(game, game.world.stores.health, cached.detail_health, changed) {
        cached = view_sync(game);
        return [true; UNIT_COUNT];
    }
    var units = cached.view.units;
    for dirty, index in changed {
        if dirty { units[index] = detail_unit(game, index as! i32); }
    }
    cached.view = detail_view(game.turn, units);
    return changed;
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
    let index = detail_adjacent_sentry(game, state);
    if index == 0 { return Report { result: Result.Missed, .. }; }
    let removed = detail_damage(game, index, state.units[index].health);
    return Report { result: if removed { Result.Removed } else { Result.Hit }, target: index, .. };
}

fn detail_adjacent_sentry(game: const Game&, state: View) -> i32 {
    var selected = emden::select<Position>(game.world, SentryFilter { emden::Presence.With, emden::Presence.Without });
    var unit = Position { Cell { .. }, Identity { 0 } };
    var best: i32 = UNIT_COUNT;
    while emden::next(game.world, selected, unit).status == emden::Status.Ok {
        if detail_adjacent(state.units[SCOUT].cell, unit.cell) { best = min(best, unit.identity.index); }
    }
    return if best < UNIT_COUNT { best } else { 0 };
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
    let counter = detail_adjacent_sentry(game, after);
    if counter != 0 {
        detail_damage(game, SCOUT, after.units[SCOUT].health);
        report.counter = counter;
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
    var cached = view_sync(game);
    let moves: Action[7] = [Action.Right, Action.Strike, Action.Strike, Action.Right, Action.Down, Action.Strike, Action.Strike];
    for action, turn in moves {
        detail_trace(game, action, output);
        let refreshed = sync_view(game, cached);
        if turn == 0 { assert(refreshed[SCOUT] && !refreshed[1] && !refreshed[2]); }
        assert(cached.view == view(game));
    }
    assert(view(game).outcome == Outcome.Victory);
}
