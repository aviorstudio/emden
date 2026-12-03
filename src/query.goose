namespace emden;

import .world;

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

fn next<S, T>(world: const World<S>&, cursor: Query&, store: const Store<T>&) -> Outcome {
    let status = detail_query_status(world, cursor, store);
    if status != Status.Ok { return Outcome { status: status, .. }; }
    if cursor.detail_second != 0 { return Outcome { status: Status.WrongQuery, .. }; }
    if cursor.detail_row >= store.detail_slots.len { return Outcome { status: Status.Done, .. }; }
    let slot = store.detail_slots[cursor.detail_row];
    cursor.detail_row++;
    return Outcome { status: Status.Ok, entity: detail_entity(world, slot) };
}

fn next<S, A, B>(world: const World<S>&, cursor: Query&, first: const Store<A>&, second: const Store<B>&) -> Outcome {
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
