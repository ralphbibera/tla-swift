/// `console.log` and `console.error`. Every text goes through these, so output keeps its order.
import Foundation

func writeStdout(_ text: String) {
  guard !text.isEmpty else { return }
  do {
    try FileHandle.standardOutput.write(contentsOf: Data(text.utf8))
  } catch {
  }
}

func writeStderr(_ text: String) {
  guard !text.isEmpty else { return }
  do {
    try FileHandle.standardError.write(contentsOf: Data(text.utf8))
  } catch {
  }
}

func logStdout(_ text: String) {
  writeStdout("\(text)\n")
}

func logStderr(_ text: String) {
  writeStderr("\(text)\n")
}
