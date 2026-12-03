namespace emden;

import .world;

enum ChangeStart { Now, Oldest }

struct ChangeCursor {
    detail_owner: u64,
    detail_store: u32,
    detail_next:  u64,
}

struct ChangeOutcome {
    status: Status,
    change: Change = Change { .. },
}

// Subscribe at the current head after taking a snapshot, or start with the
// oldest change the store still holds.
fn changes<T>(store: const Store<T>&, start: ChangeStart = ChangeStart.Now) -> ChangeCursor {
    let first = if start == ChangeStart.Now { store.detail_change_end }
                else { store.detail_change_end - (store.detail_changes.len as u64) };
    return ChangeCursor { store.detail_owner, store.detail_id, first };
}

fn next_change<T>(store: const Store<T>&, cursor: ChangeCursor&) -> ChangeOutcome {
    if store.detail_owner == 0 || cursor.detail_owner != store.detail_owner {
        return ChangeOutcome { status: Status.WrongWorld, .. };
    }
    if cursor.detail_store != store.detail_id { return ChangeOutcome { status: Status.WrongQuery, .. }; }
    let capacity = store.detail_changes.cap as u64;
    if capacity == 0 { return ChangeOutcome { status: Status.ChangeTrackingDisabled, .. }; }
    let oldest = store.detail_change_end - (store.detail_changes.len as u64);
    if cursor.detail_next < oldest { return ChangeOutcome { status: Status.ChangesLost, .. }; }
    if cursor.detail_next == store.detail_change_end { return ChangeOutcome { status: Status.Done, .. }; }
    let row = (cursor.detail_next % capacity) as! i64;
    cursor.detail_next++;
    return ChangeOutcome { Status.Ok, store.detail_changes[row] };
}
