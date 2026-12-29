/// `console.log` and `console.error`. Every text goes through these, so output keeps its order.
import Foundation

func writeStdout(_ text: String) {
  FileHandle.standardOutput.write(Data(text.utf8))
}

func writeStderr(_ text: String) {
  FileHandle.standardError.write(Data(text.utf8))
}

func logStdout(_ text: String) {
  writeStdout("\(text)\n")
}

func logStderr(_ text: String) {
  writeStderr("\(text)\n")
}
