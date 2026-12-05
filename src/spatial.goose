namespace emden;

import .world;

// A uniform-grid spatial index over integer coordinates. It stores entity handles with the
// position they were inserted at, so it works for any component layout: rebuild it from the
// positions you care about (clear, then insert each entity) and walk the cells around a point
// or rectangle. It never reads component storage and a game decides which units mean what.
//
// A walk stays valid when entities are despawned or components change, because it checks
// liveness against the world as it goes and skips stale handles. Only changing the index itself
// (`spatial_clear` or `spatial_insert`) invalidates a walk in progress.
struct Spatial {
    detail_cell:     i32,
    detail_cols:     i32,
    detail_rows:     i32,
    detail_revision: u64 = 0,
    detail_head:     i32[..],
    detail_link:     i32[..],
    detail_items:    Entity[..],
    detail_x:        i32[..],
    detail_y:        i32[..],
}

// A walk over the entities whose indexed position lies in a rectangle, or within a radius of a point.
struct SpatialCursor {
    detail_revision: u64,
    detail_x0:       i32,
    detail_y0:       i32,
    detail_x1:       i32,
    detail_y1:       i32,
    detail_cx:       i32 = 0,
    detail_cy:       i32 = 0,
    detail_next:     i32 = -1,
    // Radius search: compare squared distance to (detail_px, detail_py).
    detail_round: bool = false,
    detail_px:    i32  = 0,
    detail_py:    i32  = 0,
    detail_r2:    i64  = 0,
}

struct SpatialHit {
    status: Status,
    entity: Entity = Entity { .. },
    x:      i32    = 0,
    y:      i32    = 0,
}

// An index over positions `0..width` by `0..height` in square cells `cell` wide, holding at most
// `capacity` entries. Positions outside the area are clamped to the nearest edge cell for lookup
// but keep their real coordinates for the exact tests.
fn spatial(width: i32, height: i32, cell: i32, capacity: i64) -> Spatial {
    assert(width > 0 && height > 0 && cell > 0 && capacity >= 0);
    let cols = (width + cell - 1) / cell;
    let rows = (height + cell - 1) / cell;
    var grid = Spatial { detail_cell: cell, detail_cols: cols, detail_rows: rows, detail_head: [..cols * rows],
        detail_link: [..capacity], detail_items: [..capacity], detail_x: [..capacity], detail_y: [..capacity], .. };
    for _ in cols * rows { grid.detail_head.push(-1); }
    return grid;
}

fn spatial_count(grid: const Spatial&) -> i64 { return grid.detail_items.len; }
fn spatial_capacity(grid: const Spatial&) -> i64 { return grid.detail_items.cap; }

// Forget every entry (and invalidate walks in progress). Keeps the allocated storage.
fn spatial_clear(grid: Spatial&) {
    for i in grid.detail_head.len { grid.detail_head[i] = -1; }
    grid.detail_link.clear();
    grid.detail_items.clear();
    grid.detail_x.clear();
    grid.detail_y.clear();
    grid.detail_revision++;
}

fn detail_cell_column(grid: const Spatial&, x: i32) -> i32 {
    let c = x / grid.detail_cell;
    return if x < 0 { 0 } else if c >= grid.detail_cols { grid.detail_cols - 1 } else { c };
}

fn detail_cell_row(grid: const Spatial&, y: i32) -> i32 {
    let r = y / grid.detail_cell;
    return if y < 0 { 0 } else if r >= grid.detail_rows { grid.detail_rows - 1 } else { r };
}

// Index `entity` at (x, y). The same entity may be inserted more than once.
fn spatial_insert(grid: Spatial&, entity: Entity, x: i32, y: i32) -> Status {
    if grid.detail_items.len == grid.detail_items.cap { return Status.Capacity; }
    let id = grid.detail_items.len as! i32;
    let at = detail_cell_row(grid, y) * grid.detail_cols + detail_cell_column(grid, x);
    grid.detail_link.push(grid.detail_head[at]);
    grid.detail_items.push(entity);
    grid.detail_x.push(x);
    grid.detail_y.push(y);
    grid.detail_head[at] = id;
    grid.detail_revision++;
    return Status.Ok;
}

// Entities whose position is inside the inclusive rectangle `x0..=x1` by `y0..=y1`.
fn spatial_area(grid: const Spatial&, x0: i32, y0: i32, x1: i32, y1: i32) -> SpatialCursor {
    var cursor = SpatialCursor { detail_revision: grid.detail_revision, detail_x0: x0, detail_y0: y0, detail_x1: x1, detail_y1: y1, .. };
    cursor.detail_cx = detail_cell_column(grid, x0);
    cursor.detail_cy = detail_cell_row(grid, y0);
    cursor.detail_next = if x1 < x0 || y1 < y0 { -2 } else { grid.detail_head[cursor.detail_cy * grid.detail_cols + cursor.detail_cx] };
    return cursor;
}

// Entities within `radius` (inclusive) of (x, y), by exact distance.
fn spatial_near(grid: const Spatial&, x: i32, y: i32, radius: i32) -> SpatialCursor {
    var cursor = spatial_area(grid, x - radius, y - radius, x + radius, y + radius);
    cursor.detail_round = true;
    cursor.detail_px = x;
    cursor.detail_py = y;
    cursor.detail_r2 = radius * radius as i64;
    return cursor;
}

// The next live entity of the walk. `Done` ends it, `Invalidated` reports that the index was
// rebuilt or added to since the walk began, and `WrongWorld` that an entry belongs to another world.
fn spatial_next<S>(world: const World<S>&, grid: const Spatial&, cursor: SpatialCursor&) -> SpatialHit {
    if cursor.detail_revision != grid.detail_revision { return SpatialHit { status: Status.Invalidated, .. }; }
    if cursor.detail_next == -2 { return SpatialHit { status: Status.Done, .. }; }
    let last_column = detail_cell_column(grid, cursor.detail_x1);
    let last_row = detail_cell_row(grid, cursor.detail_y1);
    let first_column = detail_cell_column(grid, cursor.detail_x0);
    while true {
        while cursor.detail_next >= 0 {
            let id = cursor.detail_next;
            cursor.detail_next = grid.detail_link[id];
            let x = grid.detail_x[id];
            let y = grid.detail_y[id];
            if x < cursor.detail_x0 || x > cursor.detail_x1 || y < cursor.detail_y0 || y > cursor.detail_y1 { continue; }
            if cursor.detail_round {
                let dx = (x - cursor.detail_px) as i64;
                let dy = (y - cursor.detail_py) as i64;
                if dx * dx + dy * dy > cursor.detail_r2 { continue; }
            }
            let entity = grid.detail_items[id];
            if entity.world != world.detail_owner { return SpatialHit { status: Status.WrongWorld, .. }; }
            if entity_status(world, entity) != Status.Ok { continue; }
            return SpatialHit { status: Status.Ok, entity: entity, x: x, y: y };
        }
        cursor.detail_cx++;
        if cursor.detail_cx > last_column { cursor.detail_cx = first_column; cursor.detail_cy++; }
        if cursor.detail_cy > last_row { cursor.detail_next = -2; return SpatialHit { status: Status.Done, .. }; }
        cursor.detail_next = grid.detail_head[cursor.detail_cy * grid.detail_cols + cursor.detail_cx];
    }
    return SpatialHit { status: Status.Done, .. };
}

// The first live entity indexed exactly at (x, y): `Ok` with the entity, or `Missing`.
fn spatial_at<S>(world: const World<S>&, grid: const Spatial&, x: i32, y: i32) -> Outcome {
    var cursor = spatial_area(grid, x, y, x, y);
    let hit = spatial_next(world, grid, cursor);
    if hit.status == Status.Ok { return Outcome { status: Status.Ok, entity: hit.entity }; }
    return Outcome { status: if hit.status == Status.Done { Status.Missing } else { hit.status }, .. };
}
