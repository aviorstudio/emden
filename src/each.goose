namespace emden;

import .world;

// Visit components in place. The block gets writable references to the values of every entity that
// has all the given components, so a system updates a column without a lookup per component.
// The block cannot spawn, despawn or insert (it has no world to call them on), so nothing here can
// invalidate a walk. A store with change tracking records an `Updated` change for each visited
// entity, because the block may have written through its references. The stores must be distinct.

fn detail_touch<S, T>(world: const World<S>&, store: Store<T>&, slot: u32) {
    if store.detail_changes.cap != 0 { detail_record_change(store, detail_entity(world, slot), ChangeKind.Updated); }
}

fn each<S, A, F>(world: const World<S>&, first: Store<A>&) {
    if first.detail_owner != world.detail_owner { return; }
    if first.detail_changes.cap == 0 {
        for &value in first.detail_values { F(value); }
    } else {
        let slots = first.detail_slots[..];
        let values = first.detail_values[..];
        for row in slots.len {
            let a .= values[row];
            F(a);
            detail_touch(world, first, slots[row]);
        }
    }
}

fn each<S, A, B, F>(world: const World<S>&, first: Store<A>&, second: Store<B>&) {
    if first.detail_owner != world.detail_owner || second.detail_owner != world.detail_owner { return; }
    let tracked = first.detail_changes.cap != 0 || second.detail_changes.cap != 0;
    let values_a = first.detail_values[..];
    let values_b = second.detail_values[..];
    if count(second) < count(first) {
        let slots = second.detail_slots[..];
        let sparse = first.detail_sparse[..];
        for row in slots.len {
            let slot = slots[row];
            let other = sparse[slot];
            if other == DETAIL_NONE { continue; }
            let a .= values_a[other];
            let b .= values_b[row];
            F(a, b);
            if tracked { detail_touch(world, first, slot); detail_touch(world, second, slot); }
        }
    } else {
        let slots = first.detail_slots[..];
        let sparse = second.detail_sparse[..];
        for row in slots.len {
            let slot = slots[row];
            let other = sparse[slot];
            if other == DETAIL_NONE { continue; }
            let a .= values_a[row];
            let b .= values_b[other];
            F(a, b);
            if tracked { detail_touch(world, first, slot); detail_touch(world, second, slot); }
        }
    }
}

fn each<S, A, B, C, F>(world: const World<S>&, first: Store<A>&, second: Store<B>&, third: Store<C>&) {
    if first.detail_owner != world.detail_owner || second.detail_owner != world.detail_owner
        || third.detail_owner != world.detail_owner { return; }
    let tracked = first.detail_changes.cap != 0 || second.detail_changes.cap != 0 || third.detail_changes.cap != 0;
    let values_a = first.detail_values[..];
    let values_b = second.detail_values[..];
    let values_c = third.detail_values[..];
    let shortest = if count(first) <= count(second) && count(first) <= count(third) { 0 }
                   else if count(second) <= count(third) { 1 } else { 2 };
    if shortest == 0 {
        let slots = first.detail_slots[..];
        let sparse_b = second.detail_sparse[..];
        let sparse_c = third.detail_sparse[..];
        for row in slots.len {
            let slot = slots[row];
            let row_b = sparse_b[slot];
            let row_c = sparse_c[slot];
            if row_b == DETAIL_NONE || row_c == DETAIL_NONE { continue; }
            let a .= values_a[row];
            let b .= values_b[row_b];
            let c .= values_c[row_c];
            F(a, b, c);
            if tracked { detail_touch(world, first, slot); detail_touch(world, second, slot); detail_touch(world, third, slot); }
        }
    } else if shortest == 1 {
        let slots = second.detail_slots[..];
        let sparse_a = first.detail_sparse[..];
        let sparse_c = third.detail_sparse[..];
        for row in slots.len {
            let slot = slots[row];
            let row_a = sparse_a[slot];
            let row_c = sparse_c[slot];
            if row_a == DETAIL_NONE || row_c == DETAIL_NONE { continue; }
            let a .= values_a[row_a];
            let b .= values_b[row];
            let c .= values_c[row_c];
            F(a, b, c);
            if tracked { detail_touch(world, first, slot); detail_touch(world, second, slot); detail_touch(world, third, slot); }
        }
    } else {
        let slots = third.detail_slots[..];
        let sparse_a = first.detail_sparse[..];
        let sparse_b = second.detail_sparse[..];
        for row in slots.len {
            let slot = slots[row];
            let row_a = sparse_a[slot];
            let row_b = sparse_b[slot];
            if row_a == DETAIL_NONE || row_b == DETAIL_NONE { continue; }
            let a .= values_a[row_a];
            let b .= values_b[row_b];
            let c .= values_c[row];
            F(a, b, c);
            if tracked { detail_touch(world, first, slot); detail_touch(world, second, slot); detail_touch(world, third, slot); }
        }
    }
}
