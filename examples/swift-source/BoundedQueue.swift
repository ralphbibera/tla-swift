enum Job {
  case fetch, parse, upload
}

var queue: [Job] = []
var lastDequeued: Job? = nil

func enqueue(job: Job) {
  if queue.count >= 3 { return }
  queue.append(job)
}

func dequeue() {
  if queue.isEmpty { return }
  lastDequeued = queue.first
  queue.removeFirst()
}

/// @always
func withinCapacity() -> Bool {
  return queue.count >= 0 && queue.count <= 3
}

/// @always
func emptyQueueHasNoHead() -> Bool {
  return !queue.isEmpty || queue.first == nil
}
