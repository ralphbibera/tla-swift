/// The interfaces of tla-ts src/values.ts that serve comparing, updating, writing and copying values.

struct TlcFunction {
  let domain: ValueArray
  let range: ValueArray
  let low: Int?
}

final class KeptValues {
  var count = 0
}

struct ValueOrder {
  struct RankedModelValue {
    let name: TlaString
    let rank: Int
  }
  let strings: [TlaString]
  let modelValues: [RankedModelValue]
}

struct ExceptScan {
  let functionValue: FunctionValue
  let key: Value
}

/// `ExceptScan[]`, which updateFunctionAt appends to.
final class ExceptScans {
  var scans: [ExceptScan] = []
}

enum FormatPart {
  case text(String)
  case value(Value, isStrict: Bool, isNormalized: Bool)
  case setEnd(ValueArray?)
}

final class ValueWriter {
  var parts: [String] = []
  var depth = 0
  var pending: [FormatPart]?
  var isSortingSets: Bool
  init(isSortingSets: Bool) { self.isSortingSets = isSortingSets }
}

enum CopyPart {
  case value(Value, isWrittenOrderKept: Bool, isCopied: Bool)
  /// A SetValue or a MixedSetValue.
  case setEnd(ObjectValue, isCopied: Bool)
  case functionEnd(
    FunctionValue, lazy: LazyFunctionValue?, isWrittenOrderKept: Bool, isCopied: Bool)
}

final class ValueCopier {
  var depth = 0
  var pending: [CopyPart]?
  var copies: [Value] = []
}

/// The two arrays that normalizeDeeplyWithin and its helpers append to.
final class WalkedValues {
  var values: [ObjectValue] = []
}
