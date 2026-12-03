namespace emden;

let DETAIL_NONE: u32 = 4294967295;

enum Status {
    Ok,
    Capacity,
    WrongWorld,
    StaleEntity,
    AlreadyPresent,
    Missing,
    Invalidated,
    WrongQuery,
    InvalidBundle,
    Done,
    ChangeTrackingDisabled,
    ChangesLost,
}

struct Entity {
    world:      u64 = 0,
    slot:       u32 = 0,
    generation: u32 = 0,
}

struct Outcome {
    status: Status,
    entity: Entity = Entity { .. },
}

enum ChangeKind { Added, Updated, Removed }

struct Change {
    kind:   ChangeKind = ChangeKind.Added,
    entity: Entity     = Entity { .. },
}

struct DetailSlot {
    generation: u32  = 1,
    alive:      bool = false,
    next_free:  u32  = DETAIL_NONE,
}

struct Store<T> {
    detail_owner:      u64 = 0,
    detail_id:         u32 = 0,
    detail_sparse:     u32[..],
    detail_slots:      u32[..],
    detail_values:     T[..],
    detail_changes:    Change[..],
    detail_change_end: u64 = 0,
}

struct World<S> {
    detail_owner:    u64,
    detail_revision: u64 = 0,
    detail_free:     u32 = DETAIL_NONE,
    detail_alive:    i64 = 0,
    detail_slots:    DetailSlot[..],
    stores:          S,
}

fn detail_sparse_index(capacity: i64) -> u32[..] {
    var index: u32[..] = [..capacity];
    for i in capacity { index.push(DETAIL_NONE); }
    return index;
}

fn store<T>(entity_capacity: i64, capacity: i64, change_capacity: i64 = 0) -> Store<T> {
    assert(entity_capacity >= 0 && entity_capacity <= DETAIL_NONE);
    assert(capacity >= 0 && capacity <= entity_capacity);
    assert(change_capacity >= 0);
    return Store<T> {
        detail_sparse:  detail_sparse_index(entity_capacity),
        detail_slots:   [..capacity],
        detail_values:  [..capacity],
        detail_changes: [..change_capacity],
        ..
    };
}

fn world<S, Schema>(owner: u64, capacity: i64) -> World<S> {
    assert(owner != 0 && capacity >= 0 && capacity <= DETAIL_NONE);
    var result = World<S> { detail_owner: owner, detail_slots: [..capacity], stores: Schema(), .. };
    var store_id: u32 = 0;
    const for <Name, Field> in fields<S> {
        let column .= result.stores.Field;
        assert(column.detail_sparse.len == capacity && column.detail_slots.len == 0);
        store_id++;
        column.detail_owner = owner;
        column.detail_id = store_id;
    }
    return result;
}

fn entity_count<S>(world: const World<S>&) -> i64 { return world.detail_alive; }
fn capacity<S>(world: const World<S>&) -> i64 { return world.detail_slots.cap; }
fn count<T>(store: const Store<T>&) -> i64 { return store.detail_slots.len; }

fn entity_status<S>(world: const World<S>&, entity: Entity) -> Status {
    if entity.world != world.detail_owner { return Status.WrongWorld; }
    if entity.slot >= world.detail_slots.len { return Status.StaleEntity; }
    let slot = world.detail_slots[entity.slot];
    if !slot.alive || slot.generation != entity.generation { return Status.StaleEntity; }
    return Status.Ok;
}

fn is_alive<S>(world: const World<S>&, entity: Entity) -> bool {
    return entity_status(world, entity) == Status.Ok;
}

fn detail_store_status<S, T>(world: const World<S>&, store: const Store<T>&, entity: Entity) -> Status {
    if store.detail_owner != world.detail_owner { return Status.WrongWorld; }
    return entity_status(world, entity);
}

fn detail_entity<S>(world: const World<S>&, slot: u32) -> Entity {
    return Entity { world.detail_owner, slot, world.detail_slots[slot].generation };
}

fn detail_record_change<T>(store: Store<T>&, entity: Entity, kind: ChangeKind) {
    let capacity = store.detail_changes.cap;
    if capacity == 0 { return; }
    let change = Change { kind, entity };
    if store.detail_changes.len < capacity {
        store.detail_changes.push(change);
    } else {
        let row = (store.detail_change_end % (capacity as u64)) as! i64;
        store.detail_changes[row] = change;
    }
    store.detail_change_end++;
}

fn detail_remove<T>(store: Store<T>&, entity: Entity) -> bool {
    let slot = entity.slot;
    let row = store.detail_sparse[slot];
    if row == DETAIL_NONE { return false; }
    let last = store.detail_slots.len - 1;
    if row != last {
        let moved = store.detail_slots[last];
        store.detail_slots[row] = moved;
        store.detail_values[row] .= store.detail_values[last];
        store.detail_sparse[moved] = row;
    }
    store.detail_slots.pop();
    store.detail_values.pop();
    store.detail_sparse[slot] = DETAIL_NONE;
    detail_record_change(store, entity, ChangeKind.Removed);
    return true;
}

fn detail_insert<T>(store: Store<T>&, entity: Entity, value: T) {
    store.detail_sparse[entity.slot] = store.detail_slots.len as! u32;
    store.detail_slots.push(entity.slot);
    store.detail_values.push(value);
    detail_record_change(store, entity, ChangeKind.Added);
}

fn spawn<S>(world: World<S>&) -> Outcome {
    var slot = world.detail_free;
    if slot == DETAIL_NONE {
        if world.detail_slots.len == world.detail_slots.cap { return Outcome { status: Status.Capacity, .. }; }
        slot = world.detail_slots.len as! u32;
        world.detail_slots.push(DetailSlot { alive: true, .. });
    } else {
        let entry .= world.detail_slots[slot];
        world.detail_free = entry.next_free;
        entry.next_free = DETAIL_NONE;
        entry.alive = true;
    }
    world.detail_alive++;
    world.detail_revision++;
    return Outcome { status: Status.Ok, entity: detail_entity(world, slot) };
}

fn spawn<S, B>(world: World<S>&, bundle: B) -> Outcome {
    const for <Name, Value> in fields<B> {
        var matched = false;
        const for <StoreName, Column> in fields<S> {
            const if Name == StoreName {
                matched = true;
                let column .= world.stores.Column;
                if column.detail_slots.len == column.detail_slots.cap { return Outcome { status: Status.Capacity, .. }; }
            }
        }
        if !matched { return Outcome { status: Status.InvalidBundle, .. }; }
    }
    let result = spawn(world);
    if result.status != Status.Ok { return result; }
    const for <Name, Value> in fields<B> {
        const for <StoreName, Column> in fields<S> {
            const if Name == StoreName { detail_insert(world.stores.Column, result.entity, bundle.Value); }
        }
    }
    return result;
}

fn despawn<S>(world: World<S>&, entity: Entity) -> Status {
    let status = entity_status(world, entity);
    if status != Status.Ok { return status; }
    const for <Name, Field> in fields<S> { detail_remove(world.stores.Field, entity); }
    let entry .= world.detail_slots[entity.slot];
    entry.alive = false;
    if entry.generation < DETAIL_NONE {
        entry.generation++;
        entry.next_free = world.detail_free;
        world.detail_free = entity.slot;
    }
    world.detail_alive--;
    world.detail_revision++;
    return Status.Ok;
}

fn reset<S>(world: World<S>&, fresh_owner: u64) -> Status {
    if fresh_owner == 0 || fresh_owner == world.detail_owner { return Status.WrongWorld; }
    const for <Name, Field> in fields<S> {
        let column .= world.stores.Field;
        for slot in column.detail_slots { column.detail_sparse[slot] = DETAIL_NONE; }
        column.detail_slots.clear();
        column.detail_values.clear();
        column.detail_changes.clear();
        column.detail_change_end = 0;
        column.detail_owner = fresh_owner;
    }
    world.detail_slots.clear();
    world.detail_owner = fresh_owner;
    world.detail_free = DETAIL_NONE;
    world.detail_alive = 0;
    world.detail_revision = 0;
    return Status.Ok;
}

fn has<S, T>(world: const World<S>&, store: const Store<T>&, entity: Entity) -> bool {
    return detail_store_status(world, store, entity) == Status.Ok && store.detail_sparse[entity.slot] != DETAIL_NONE;
}

fn read<S, T>(world: const World<S>&, store: const Store<T>&, entity: Entity, out: T&) -> Status {
    let status = detail_store_status(world, store, entity);
    if status != Status.Ok { return status; }
    let row = store.detail_sparse[entity.slot];
    if row == DETAIL_NONE { return Status.Missing; }
    out = store.detail_values[row];
    return Status.Ok;
}

fn insert<S, T>(world: World<S>&, store: Store<T>&, entity: Entity, value: T) -> Status {
    let status = detail_store_status(world, store, entity);
    if status != Status.Ok { return status; }
    if store.detail_sparse[entity.slot] != DETAIL_NONE { return Status.AlreadyPresent; }
    if store.detail_slots.len == store.detail_slots.cap { return Status.Capacity; }
    detail_insert(store, entity, value);
    world.detail_revision++;
    return Status.Ok;
}

fn replace<S, T>(world: const World<S>&, store: Store<T>&, entity: Entity, value: T) -> Status {
    let status = detail_store_status(world, store, entity);
    if status != Status.Ok { return status; }
    let row = store.detail_sparse[entity.slot];
    if row == DETAIL_NONE { return Status.Missing; }
    store.detail_values[row] .= value;
    detail_record_change(store, entity, ChangeKind.Updated);
    return Status.Ok;
}

fn remove<S, T>(world: World<S>&, store: Store<T>&, entity: Entity) -> Status {
    let status = detail_store_status(world, store, entity);
    if status != Status.Ok { return status; }
    if !detail_remove(store, entity) { return Status.Missing; }
    world.detail_revision++;
    return Status.Ok;
}
