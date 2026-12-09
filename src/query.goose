namespace emden;

import .world;

// The cursor steps are `inline fn`: a walk calls `next` once per row, and when the compiler left it as a
// call (it does once a program calls `next` from a second place) every row repeated the layout walk to
// find each store. Inlined, that work leaves the loop; a two-store walk went from about 9 ns to 2 ns a row.

struct Query {
    detail_owner:    u64,
    detail_revision: u64,
    detail_first:    u32,
    detail_second:   u32  = 0,
    detail_row:      i64  = 0,
    detail_reverse:  bool = false,
}

fn query<S, T>(world: const World<S>&, store: const Store<T>&) -> Query {
    let owner = if store.detail_owner == world.detail_owner { world.detail_owner } else { 0 };
    return Query { detail_owner: owner, detail_revision: world.detail_revision, detail_first: store.detail_id, .. };
}

fn join<S, A, B>(world: const World<S>&, first: const Store<A>&, second: const Store<B>&) -> Query {
    let owner = if first.detail_owner == world.detail_owner && second.detail_owner == world.detail_owner { world.detail_owner } else { 0 };
    return Query {
        detail_owner:    owner,
        detail_revision: world.detail_revision,
        detail_first:    first.detail_id,
        detail_second:   second.detail_id,
        detail_reverse:  count(second) < count(first),
        ..
    };
}

fn detail_query_status<S, T>(world: const World<S>&, cursor: const Query&, first: const Store<T>&) -> Status {
    if first.detail_owner != world.detail_owner || cursor.detail_owner != world.detail_owner { return Status.WrongWorld; }
    if cursor.detail_revision != world.detail_revision { return Status.Invalidated; }
    if cursor.detail_first != first.detail_id { return Status.WrongQuery; }
    return Status.Ok;
}

inline fn next<S, T>(world: const World<S>&, cursor: Query&, store: const Store<T>&) -> Outcome {
    let status = detail_query_status(world, cursor, store);
    if status != Status.Ok { return Outcome { status: status, .. }; }
    if cursor.detail_second != 0 { return Outcome { status: Status.WrongQuery, .. }; }
    if cursor.detail_row >= store.detail_slots.len { return Outcome { status: Status.Done, .. }; }
    let slot = store.detail_slots[cursor.detail_row];
    cursor.detail_row++;
    return Outcome { status: Status.Ok, entity: detail_entity(world, slot) };
}

inline fn next<S, A, B>(world: const World<S>&, cursor: Query&, first: const Store<A>&, second: const Store<B>&) -> Outcome {
    let status = detail_query_status(world, cursor, first);
    if status != Status.Ok { return Outcome { status: status, .. }; }
    if second.detail_owner != world.detail_owner { return Outcome { status: Status.WrongWorld, .. }; }
    if cursor.detail_second != second.detail_id || cursor.detail_second == 0 { return Outcome { status: Status.WrongQuery, .. }; }
    let driving = if cursor.detail_reverse { second.detail_slots[..] } else { first.detail_slots[..] };
    let sparse = if cursor.detail_reverse { first.detail_sparse[..] } else { second.detail_sparse[..] };
    while cursor.detail_row < driving.len {
        let slot = driving[cursor.detail_row];
        cursor.detail_row++;
        if sparse[slot] != DETAIL_NONE { return Outcome { status: Status.Ok, entity: detail_entity(world, slot) }; }
    }
    return Outcome { status: Status.Done, .. };
}

enum Presence { With, Without }
struct NoFilters {}

// Projection and filter field names identify stores in the world schema.
struct Selection<R, F> {
    detail_owner:    u64,
    detail_revision: u64,
    detail_filters:  F,
    detail_status:   Status = Status.Ok,
    detail_driver:   u32    = 0,
    detail_row:      i64    = 0,
}

fn select<R, S>(world: const World<S>&) -> Selection<R, NoFilters> {
    return select<R>(world, NoFilters {});
}

fn select<R, S, F>(world: const World<S>&, filters: F) -> Selection<R, F> {
    var cursor = Selection<R, F> { detail_owner: world.detail_owner, detail_revision: world.detail_revision,
        detail_filters: filters, .. };
    var shortest = world.detail_slots.len + 1;
    const for <Name, Value> in fields<R> {
        var found = false;
        const for <StoreName, Field> in fields<S> {
            const if Name == StoreName {
                found = true;
                let column .= world.stores.Field;
                if count(column) < shortest {
                    shortest = count(column);
                    cursor.detail_driver = column.detail_id;
                }
            }
        }
        if !found { cursor.detail_status = Status.WrongQuery; }
    }
    const for <Name, Filter> in fields<F> {
        var found = false;
        const for <StoreName, Field> in fields<S> {
            const if Name == StoreName {
                found = true;
                let column .= world.stores.Field;
                if filters.Filter == Presence.With && count(column) < shortest {
                    shortest = count(column);
                    cursor.detail_driver = column.detail_id;
                }
            }
        }
        if !found { cursor.detail_status = Status.WrongQuery; }
    }
    return cursor;
}

let DETAIL_EMPTY_SLOTS: u32[0] = [];

fn detail_selection_slots<S>(world: const World<S>&, driver: u32) -> const u32[:] {
    const for <Name, Field> in fields<S> {
        let column .= world.stores.Field;
        if column.detail_id == driver { return column.detail_slots[..]; }
    }
    return DETAIL_EMPTY_SLOTS[..];
}

inline fn next<S, R, F>(world: const World<S>&, cursor: Selection<R, F>&, values: R&) -> Outcome {
    if cursor.detail_owner != world.detail_owner { return Outcome { status: Status.WrongWorld, .. }; }
    if cursor.detail_revision != world.detail_revision { return Outcome { status: Status.Invalidated, .. }; }
    if cursor.detail_status != Status.Ok { return Outcome { status: cursor.detail_status, .. }; }
    let driving = detail_selection_slots(world, cursor.detail_driver);
    let rows = if cursor.detail_driver == 0 { world.detail_slots.len } else { driving.len };
    while cursor.detail_row < rows {
        let row = cursor.detail_row;
        cursor.detail_row++;
        let slot = if cursor.detail_driver == 0 { row as! u32 } else { driving[row] };
        if !world.detail_slots[slot].alive { continue; }
        var matches = true;
        const for <Name, Value> in fields<R> {
            const for <StoreName, Field> in fields<S> {
                const if Name == StoreName {
                    matches = matches && world.stores.Field.detail_sparse[slot] != DETAIL_NONE;
                }
            }
        }
        const for <Name, Filter> in fields<F> {
            const for <StoreName, Field> in fields<S> {
                const if Name == StoreName {
                    let present = world.stores.Field.detail_sparse[slot] != DETAIL_NONE;
                    matches = matches && present == (cursor.detail_filters.Filter == Presence.With);
                }
            }
        }
        if !matches { continue; }
        const for <Name, Value> in fields<R> {
            const for <StoreName, Field> in fields<S> {
                const if Name == StoreName {
                    let column .= world.stores.Field;
                    values.Value = column.detail_values[column.detail_sparse[slot]];
                }
            }
        }
        return Outcome { status: Status.Ok, entity: detail_entity(world, slot) };
    }
    return Outcome { status: Status.Done, .. };
}
