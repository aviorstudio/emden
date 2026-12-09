namespace emden;

import .world;
import std;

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
    // Aligned stores: when the shorter store's entities are exactly the first rows of the longer one, in the same
    // order (stores filled in step stay that way, `pack` restores it), the walk is linear over both columns with no
    // sparse lookup, which also lets the compiler vectorize the block.
    let rows = min(count(first), count(second));
    if first.detail_slots[..rows] == second.detail_slots[..rows] {
        let slots = first.detail_slots[..rows];
        let column_a = values_a[..rows];
        let column_b = values_b[..rows];
        if tracked {
            for row in rows {
                let a .= column_a[row];
                let b .= column_b[row];
                F(a, b);
                detail_touch(world, first, slots[row]);
                detail_touch(world, second, slots[row]);
            }
        } else {
            for row in rows {
                let a .= column_a[row];
                let b .= column_b[row];
                F(a, b);
            }
        }
        return;
    }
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
    let rows = min(count(first), min(count(second), count(third)));
    if first.detail_slots[..rows] == second.detail_slots[..rows] && first.detail_slots[..rows] == third.detail_slots[..rows] {
        let slots = first.detail_slots[..rows];
        let column_a = values_a[..rows];
        let column_b = values_b[..rows];
        let column_c = values_c[..rows];
        if tracked {
            for row in rows {
                let a .= column_a[row];
                let b .= column_b[row];
                let c .= column_c[row];
                F(a, b, c);
                detail_touch(world, first, slots[row]);
                detail_touch(world, second, slots[row]);
                detail_touch(world, third, slots[row]);
            }
        } else {
            for row in rows {
                let a .= column_a[row];
                let b .= column_b[row];
                let c .= column_c[row];
                F(a, b, c);
            }
        }
        return;
    }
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

// Put the entities that have both components first in both stores, in the same order, so `each` over the two walks
// both columns linearly with no sparse lookup. `each` does this walk by itself whenever the stores are aligned, which is
// what two stores filled in step stay as; despawns and removals shuffle the rows (a removal moves the last row into
// the hole of each store separately), and `pack` restores the alignment in one pass. It moves rows only: no component
// value, entity or change record is touched. It bumps the world revision, so open cursors report `Invalidated`.
// Returns true when every entity of the shorter store is also in the longer one, the case where `each` takes the
// linear walk; with entities in only one of the two stores the walk still visits the right entities, through lookups.
fn detail_swap_rows<T>(store: Store<T>&, a: i64, b: i64) {
    if a == b { return; }
    let slot_a = store.detail_slots[a];
    let slot_b = store.detail_slots[b];
    store.detail_slots[a] = slot_b;
    store.detail_slots[b] = slot_a;
    let value_a = store.detail_values[a];
    store.detail_values[a] .= store.detail_values[b];
    store.detail_values[b] .= value_a;
    store.detail_sparse[slot_a] = b as! u32;
    store.detail_sparse[slot_b] = a as! u32;
}

fn pack<S, A, B>(world: World<S>&, first: Store<A>&, second: Store<B>&) -> bool {
    if first.detail_owner != world.detail_owner || second.detail_owner != world.detail_owner { return false; }
    var shared: i64 = 0;
    for row in first.detail_slots.len {
        let other = second.detail_sparse[first.detail_slots[row]];
        if other == DETAIL_NONE { continue; }
        detail_swap_rows(first, row, shared);
        detail_swap_rows(second, other as i64, shared);
        shared++;
    }
    world.detail_revision++;
    return shared == min(count(first), count(second));
}
