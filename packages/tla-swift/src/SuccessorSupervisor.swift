/// tla-ts src/successor-supervisor.ts
import Foundation

struct SupervisorData {
  let start: WorkerStart
  let ports: [SuccessorPort]
  let stackSizeBytes: Int
}

private final class SuccessorWorkerThread: Thread {
  private let data: WorkerData

  init(_ data: WorkerData, stackSizeBytes: Int) {
    self.data = data
    super.init()
    self.stackSize = stackSizeBytes
    self.name = "tla-successor-worker-\(data.worker)"
  }

  override func main() {
    let control = data.start.control
    do {
      try runSuccessorWorker(data)
    } catch let error as TlaWithheldValueError {
      data.port.postMessage(WorkerMessage.withheld(definition: error.definition))
    } catch {
      control.store(getStatusWord(data.worker), successorWorkerGone)
      control.notify(successorControlResults)
      return
    }
    control.store(getStatusWord(data.worker), successorWorkerGone)
    control.notify(successorControlResults)
  }
}

@discardableResult
func runSuccessorSupervisor(_ data: SupervisorData) -> [Thread] {
  var threads: [Thread] = []
  threads.reserveCapacity(data.ports.count)
  for worker in 0..<data.ports.count {
    let workerData = WorkerData(start: data.start, port: data.ports[worker], worker: worker)
    let thread = SuccessorWorkerThread(workerData, stackSizeBytes: data.stackSizeBytes)
    thread.start()
    threads.append(thread)
  }
  return threads
}
