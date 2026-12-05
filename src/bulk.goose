namespace emden;

import .world;

// Bulk operations. They keep structural changes in one call so a game never has to hold a query
// cursor (which any spawn or despawn invalidates) while it edits the world.

// Copy the entities that have a component in `store` into `out` (appending, in storage order).
// The copy is a snapshot: spawn and despawn while walking it, checking `is_alive` for entries an
// earlier step may have removed. Returns `Capacity` if `out` filled up before every entity fit.
fn collect<S, T>(world: const World<S>&, store: const Store<T>&, out: Entity[..]&) -> Status {
    if store.detail_owner != world.detail_owner { return Status.WrongWorld; }
    for slot in store.detail_slots {
        if out.len == out.cap { return Status.Capacity; }
        out.push(detail_entity(world, slot));
    }
    return Status.Ok;
}

// Despawn every entity that has a component in `store`. Returns how many were despawned.
fn despawn_all<S, T>(world: World<S>&, store: Store<T>&) -> i64 {
    if store.detail_owner != world.detail_owner { return 0; }
    var removed: i64 = 0;
    while store.detail_slots.len > 0 {
        let slot = store.detail_slots[store.detail_slots.len - 1];
        if despawn(world, detail_entity(world, slot)) == Status.Ok { removed++; }
    }
    return removed;
}

// Despawn every entity whose component in `store` makes `Predicate(value)` true. Returns how many.
fn despawn_where<S, T, Predicate>(world: World<S>&, store: Store<T>&) -> i64 {
    if store.detail_owner != world.detail_owner { return 0; }
    var removed: i64 = 0;
    var row = store.detail_slots.len - 1;
    // Walking down is safe: a removal moves the last row, which was already visited, into the gap.
    while row >= 0 {
        if row < store.detail_slots.len && Predicate(store.detail_values[row]) {
            let slot = store.detail_slots[row];
            if despawn(world, detail_entity(world, slot)) == Status.Ok { removed++; }
        }
        row--;
    }
    return removed;
}

// Despawn each live entity in the list (stale handles are skipped). Returns how many were despawned.
fn despawn_many<S>(world: World<S>&, entities: const Entity[:]) -> i64 {
    var removed: i64 = 0;
    for entity in entities { if despawn(world, entity) == Status.Ok { removed++; } }
    return removed;
}
