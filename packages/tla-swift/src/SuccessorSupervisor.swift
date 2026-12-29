/// tla-ts src/successor-supervisor.ts
import Foundation

struct SupervisorData {
  let start: WorkerStart
  let ports: [SuccessorPort]
  let stackSizeBytes: Int
}

@discardableResult
func runSuccessorSupervisor(_ data: SupervisorData) -> [Thread] {
  var threads: [Thread] = []
  threads.reserveCapacity(data.ports.count)
  for worker in 0..<data.ports.count {
    let workerData = WorkerData(start: data.start, port: data.ports[worker], worker: worker)
    let thread = Thread {
      let control = workerData.start.control
      do {
        try runSuccessorWorker(workerData)
      } catch let error as TlaWithheldValueError {
        workerData.port.postMessage(WorkerMessage.withheld(definition: error.definition))
      } catch {
        control.store(getStatusWord(workerData.worker), successorWorkerGone)
        control.notify(successorControlResults)
        return
      }
      control.store(getStatusWord(workerData.worker), successorWorkerGone)
      control.notify(successorControlResults)
    }
    thread.stackSize = data.stackSizeBytes
    thread.name = "tla-successor-worker-\(worker)"
    thread.start()
    threads.append(thread)
  }
  return threads
}
