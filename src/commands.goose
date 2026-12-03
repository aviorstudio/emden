namespace emden;

import .world;

struct Queue<T> {
    detail_entries: T[..],
    detail_head:    i64 = 0,
    detail_count:   i64 = 0,
}

fn queue<T>(capacity: i64) -> Queue<T> {
    assert(capacity >= 0);
    return Queue<T> { detail_entries: [..capacity], .. };
}

fn count<T>(queue: const Queue<T>&) -> i64 { return queue.detail_count; }
fn capacity<T>(queue: const Queue<T>&) -> i64 { return queue.detail_entries.cap; }

fn enqueue<T>(queue: Queue<T>&, command: T) -> Status {
    let capacity = queue.detail_entries.cap;
    if queue.detail_count == capacity { return Status.Capacity; }
    let row = (queue.detail_head + queue.detail_count) % capacity;
    if row == queue.detail_entries.len {
        queue.detail_entries.push(command);
    } else {
        queue.detail_entries[row] .= command;
    }
    queue.detail_count++;
    return Status.Ok;
}

enum Dequeued<T> { Item { value: T }, Empty }

fn dequeue<T>(queue: Queue<T>&) -> Dequeued<T> {
    if queue.detail_count == 0 { return Dequeued<T>.Empty; }
    let command = queue.detail_entries[queue.detail_head];
    queue.detail_head = (queue.detail_head + 1) % queue.detail_entries.cap;
    queue.detail_count--;
    return Dequeued<T>.Item { value: command };
}

fn flush<W, T, Apply>(state: W&, queue: Queue<T>&) -> Outcome[..] {
    let pending = queue.detail_count;
    var outcomes: Outcome[..] = [..pending];
    for i in pending {
        match dequeue(queue) {
            Item command => outcomes.push(Apply(state, command.value)),
            Empty => { break; },
        }
    }
    return outcomes;
}
