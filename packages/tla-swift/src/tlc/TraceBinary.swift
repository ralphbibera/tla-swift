import Foundation

/// Writes the gzip-compressed value file TLC's `_TLCTrace` module serializes a counterexample to.
func writeTraceBinary(
  steps: [(State, Action?)], module: Module, moduleName: String
) throws -> Data {
  var bytes: [UInt8] = []
  func int32(_ value: Int32) {
    let bits = UInt32(bitPattern: value)
    bytes.append(UInt8((bits >> 24) & 0xFF))
    bytes.append(UInt8((bits >> 16) & 0xFF))
    bytes.append(UInt8((bits >> 8) & 0xFF))
    bytes.append(UInt8(bits & 0xFF))
  }
  func short(_ value: Int16) {
    let bits = UInt16(bitPattern: value)
    bytes.append(UInt8((bits >> 8) & 0xFF))
    bytes.append(UInt8(bits & 0xFF))
  }
  func nat(_ value: Int) {
    if value < 32768 {
      short(Int16(value))
    } else {
      let negative = -value
      short(Int16(truncatingIfNeeded: negative >> 16))
      short(Int16(truncatingIfNeeded: negative))
    }
  }
  func stringBytes(_ text: String, location: Int32) {
    let utf8 = Array(text.utf8)
    int32(0)
    int32(location)
    int32(Int32(utf8.count))
    bytes.append(contentsOf: utf8)
  }
  func fieldName(_ name: String) {
    bytes.append(3)
    stringBytes(name, location: name == "x" ? 0 : -1)
  }
  func writeValue(_ value: Value) {
    switch value {
    case .bool(let isTrue):
      bytes.append(0)
      bytes.append(isTrue ? 1 : 0)
    case .integer(let number):
      bytes.append(1)
      int32(number)
    case .string(let text):
      bytes.append(3)
      stringBytes(text.text, location: 0)
    case .model(let model):
      bytes.append(21)
      short(Int16(truncatingIfNeeded: model.name.token))
    case .record(let record):
      record.normalize()
      bytes.append(4)
      int32(Int32(record.names.count))
      for (name, item) in zip(record.names, record.values) {
        fieldName(name.text)
        writeValue(item)
      }
    case .tuple(let tuple):
      bytes.append(7)
      nat(tuple.elements.count)
      for element in tuple.elements { writeValue(element) }
    case .set(let set):
      try? set.normalize()
      bytes.append(5)
      int32(Int32(set.elements.count))
      for element in set.elements { writeValue(element) }
    case .interval(let interval):
      bytes.append(23)
      int32(interval.low)
      int32(interval.high)
    default:
      bytes.append(3)
      stringBytes(value.description, location: 0)
    }
  }
  func record(_ fields: [(String, () -> Void)]) {
    bytes.append(4)
    int32(Int32(fields.count))
    for (name, body) in fields {
      fieldName(name)
      body()
    }
  }
  func traceRecord(_ index: Int) -> (String, Value) {
    let variable = module.variables.first ?? Symbol("x", .variable, at: .unknown)
    let value = steps[index].0[variable] ?? .integer(0)
    return (variable.name, value)
  }
  func stepTuple(_ index: Int) {
    bytes.append(7)
    nat(2)
    bytes.append(1)
    int32(Int32(index + 1))
    let (name, value) = traceRecord(index)
    record([(name, { writeValue(value) })])
  }

  record([
    ("vars", {
      bytes.append(5)
      int32(Int32(module.variables.count))
      for variable in module.variables {
        bytes.append(3)
        stringBytes(variable.name, location: 0)
      }
    }),
    ("counterexample", {
      record([
        ("state", {
          bytes.append(5)
          int32(Int32(steps.count))
          for index in 0..<steps.count { stepTuple(index) }
        }),
        ("action", {
          bytes.append(5)
          int32(Int32(max(steps.count - 1, 0)))
          for index in 1..<max(steps.count, 1) {
            bytes.append(7)
            nat(3)
            stepTuple(index - 1)
            let action = steps[index].1
            let name = action?.definition?.name ?? action?.name ?? "UnnamedAction"
            let location = action?.expression.location ?? .unknown
            record([
              ("name", {
                bytes.append(3)
                stringBytes(name, location: -1)
              }),
              ("location", {
                record([
                  ("beginLine", {
                    bytes.append(1)
                    int32(Int32(location.beginLine))
                  }),
                  ("beginColumn", {
                    bytes.append(1)
                    int32(Int32(location.beginColumn))
                  }),
                  ("endLine", {
                    bytes.append(1)
                    int32(Int32(location.endLine))
                  }),
                  ("endColumn", {
                    bytes.append(1)
                    int32(Int32(location.endColumn))
                  }),
                  ("module", {
                    bytes.append(3)
                    stringBytes(location.module, location: -1)
                  }),
                ])
              }),
            ])
            stepTuple(index)
          }
        }),
      ])
    }),
  ])

  return try gzip(Data(bytes))
}

private func gzip(_ data: Data) throws -> Data {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = ["gzip", "-nc"]
  let input = Pipe()
  let output = Pipe()
  process.standardInput = input
  process.standardOutput = output
  process.standardError = Pipe()
  try process.run()
  input.fileHandleForWriting.write(data)
  try? input.fileHandleForWriting.close()
  let compressed = output.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  guard process.terminationStatus == 0 else {
    throw EvaluationError("gzip failed")
  }
  return compressed
}
