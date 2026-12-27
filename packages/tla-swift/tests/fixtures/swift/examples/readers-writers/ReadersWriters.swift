enum Actor {
  case a1, a2
}

enum Access {
  case read, write
}

struct Request {
  let access: Access
  let actor: Actor
}

var readers: Set<Actor> = []
var writers: Set<Actor> = []
var waiting: [Request] = []

private func getAllActors() -> Set<Actor> {
  return [.a1, .a2]
}

private func isWaiting(_ access: Access, _ actor: Actor) -> Bool {
  return waiting.contains { $0.access == access && $0.actor == actor }
}

/// @fair
func tryRead(_ actor: Actor) {
  if isWaiting(.read, actor) { return }
  waiting.append(Request(access: .read, actor: actor))
}

/// @fair
func tryWrite(_ actor: Actor) {
  if isWaiting(.write, actor) { return }
  waiting.append(Request(access: .write, actor: actor))
}

/// @fair
func readOrWrite() {
  if waiting.isEmpty || !writers.isEmpty
    || (waiting[0].access == .write && !readers.isEmpty)
  {
    return
  }
  let request = waiting[0]
  waiting.removeFirst()
  if request.access == .read {
    readers.insert(request.actor)
  } else {
    writers.insert(request.actor)
  }
}

/// @fair
func stop(_ actor: Actor) {
  if !readers.union(writers).contains(actor) { return }
  if readers.contains(actor) {
    readers.remove(actor)
  } else {
    writers.remove(actor)
  }
}

/// @always
func typeOK() -> Bool {
  return readers.isSubset(of: getAllActors())
    && writers.isSubset(of: getAllActors())
    && waiting.allSatisfy { request in
      request.actor == .a1 || request.actor == .a2
    }
}

/// @always
func safety() -> Bool {
  return !(!readers.isEmpty && !writers.isEmpty) && writers.count <= 1
}
