/// tla-ts src/builtins.ts

private let coreOperatorNames: Set<String> = [
  "=", "#", "~", "<=>", "/\\", "\\/", "=>", "\\in", "\\notin", "\\subseteq", "\\cup", "\\cap",
  "\\", "SUBSET", "UNION", "DOMAIN", "+", "-", "*", "^", "\\div", "%", "..", "Seq",
  "IsFiniteSet",
]

private func createArgumentError(_ name: String, _ message: String) -> TlaEvaluationError {
  coreOperatorNames.contains(name) ? TlaEvaluationError(message) : TlaModuleError(message)
}

func createModuleArgumentError(
  _ position: String, _ name: String, _ expected: String, _ value: Value
) throws -> TlaModuleError {
  TlaModuleError(
    "The \(position) argument of \(name) should be a \(expected), but instead it is:\n\(prettyPrint(try formatValue(value)))"
  )
}

func createWrongValueError(_ name: String, _ expected: String, _ value: Value) throws
  -> TlaModuleError
{
  TlaModuleError(
    "Applying \(name) to the following value,\nwhich is not \(expected):\n\(prettyPrint(try formatValue(value)))"
  )
}

func getSetArgumentElements(
  _ value: Value, _ name: String, _ expected: String, _ reported: Value? = nil
) throws -> ValueArray {
  if !isSetValue(value) || isOverriddenSet(value) {
    throw try createWrongValueError(name, expected, reported ?? value)
  }
  let set = try toSetEnumLikeTlc(value)
  try markSortedSet(.object(set))
  return set.elements
}

func getValue(_ args: ValueArray, _ index: Int, _ name: String) throws -> Value {
  guard index < args.length else {
    throw createArgumentError(name, "\(name) expects a value as argument \(index + 1)")
  }
  return args[index]
}

func getBoolean(_ args: ValueArray, _ index: Int, _ name: String) throws -> Bool {
  let value = try getValue(args, index, name)
  guard case .boolean(let boolean) = value else {
    throw createArgumentError(
      name, "\(name) expects a boolean but received \(try formatValue(value))")
  }
  return boolean
}

func getOperator(_ args: ValueArray, _ index: Int, _ name: String) throws -> OperatorValue {
  guard index < args.length, case .object(let object) = args[index], object.kind == .operator
  else {
    throw createArgumentError(name, "\(name) expects an operator as argument \(index + 1)")
  }
  return object.asOperator
}

func defineConstant(_ name: String, _ value: Value) -> Builtin {
  Builtin(
    name: name, arity: 0, evaluate: { _, _ in value }, evaluateUnary: nil, evaluateBinary: nil)
}

func defineOperator(
  _ name: String, _ arity: Int, _ evaluate: @escaping (ValueArray) throws -> Value
) -> Builtin {
  Builtin(
    name: name, arity: arity, evaluate: { args, _ in try evaluate(args) },
    evaluateUnary: arity == 1 ? { value in try evaluate(ValueArray([value])) } : nil,
    evaluateBinary: arity == 2
      ? { left, right in try evaluate(ValueArray([left, right])) } : nil)
}

func defineContextOperator(
  _ name: String, _ arity: Int, _ evaluate: @escaping (ValueArray, Context?) throws -> Value
) -> Builtin {
  Builtin(
    name: name, arity: arity, evaluate: evaluate, evaluateUnary: nil, evaluateBinary: nil)
}

func defineHigherOrderOperator(
  _ name: String, _ arity: Int, _ evaluate: @escaping (ValueArray, Context?) throws -> Value
) -> Builtin {
  Builtin(
    name: name, arity: arity, evaluate: evaluate, evaluateUnary: nil, evaluateBinary: nil)
}

func defineStateOperator(
  _ name: String, _ arity: Int, _ evaluate: @escaping (ValueArray, Context?) throws -> Value
) -> Builtin {
  let builtin = Builtin(
    name: name, arity: arity, evaluate: evaluate, evaluateUnary: nil, evaluateBinary: nil)
  builtin.isStateLevel = true
  return builtin
}

func defineBinary(_ name: String, _ compute: @escaping (Value, Value) throws -> Value) -> Builtin {
  Builtin(
    name: name, arity: 2,
    evaluate: { args, _ in
      try compute(try getValue(args, 0, name), try getValue(args, 1, name))
    },
    evaluateUnary: nil, evaluateBinary: compute)
}

func isOutOfRange(_ value: Int) -> Bool {
  (value > maximumInteger || value < minimumInteger) && !allowsWideIntegers
}

func createOverflowError(_ computation: String) -> TlaModuleError {
  TlaModuleError("Overflow when computing \(computation)")
}

private let javaClasses: [String: String] = [
  "ModelValue": "ModelValue",
  "Set": "SetEnumValue",
  "Interval": "IntervalValue",
  "InfiniteSet": "UserValue",
  "SequenceSet": "UserValue",
  "Subset": "SubsetValue",
  "KSubset": "KSubsetValue",
  "FunctionSet": "SetOfFcnsValue",
  "RecordSet": "SetOfRcdsValue",
  "ProductSet": "SetOfTuplesValue",
  "FilteredSet": "SetPredValue",
  "LazyFunction": "FcnLambdaValue",
  "Union": "UnionValue",
  "MixedSet": "SetEnumValue",
]

private let kindStrings: [String: String] = [
  "BoolValue": "a Boolean value",
  "IntValue": "an integer",
  "StringValue": "a string",
  "RecordValue": "a record",
  "SetEnumValue": "a set of the form {e1, ... ,eN}",
  "SetPredValue": "a set of the form {x \\in S : expr}",
  "TupleValue": "a tuple",
  "FcnLambdaValue": "a function of the form  [x \\in S |-> expr]",
  "FcnRcdValue": "a function  of the form (d1 :> e1 @@ ... @@ dN :> eN)",
  "OpLambdaValue": "an operator",
  "MethodValue": "a java method",
  "SetOfFcnsValue": "a set of the form [S -> T]",
  "SetOfRcdsValue": "a set of the form [d1 : S1, ... , dN : SN]",
  "SetOfTuplesValue": "a cartesian product",
  "SubsetValue": "a set of the form SUBSET S",
  "KSubsetValue": "a set of the form SUBSET S",
  "SetDiffValue": "a set of the form S \\ T",
  "SetCapValue": "a set of the form S \\cap T",
  "SetCupValue": "a set of the form S \\cup T",
  "ModelValue": "a model value",
  "UserValue": "a special set constant",
  "IntervalValue": "a set of the form i..j",
  "UnionValue": "a set of the form UNION  S",
]

func getJavaClassName(_ value: Value) -> String {
  switch value {
  case .number: return "IntValue"
  case .string: return "StringValue"
  case .boolean: return "BoolValue"
  case .object(let object):
    if object.kind == .setOperation {
      switch object.asSetOperation.`operator` {
      case .cup: return "SetCupValue"
      case .cap: return "SetCapValue"
      case .minus: return "SetDiffValue"
      }
    }
    if object.kind == .operator {
      return object.asOperator.javaClass == .opLambdaValue ? "OpLambdaValue" : "MethodValue"
    }
    if object.kind != .function { return javaClasses[object.kind.name] ?? "" }
    let functionClass = getFunctionClass(value)
    if functionClass == nil { return "FcnRcdValue" }
    switch functionClass! {
    case .lambda: return "FcnLambdaValue"
    case .tuple: return "TupleValue"
    case .record: return "RecordValue"
    }
  }
}

func getKindString(_ value: Value) -> String {
  kindStrings[getJavaClassName(value)] ?? ""
}

func createClassCastError(_ valueClass: String, _ targetClass: String) -> TlaEvaluationError {
  TlaEvaluationError(
    "class \(valueClass) cannot be cast to class \(targetClass) (\(valueClass) and \(targetClass) are in unnamed module of loader 'app')"
  )
}

private func formatJavaOverrideError(_ signature: String, _ message: String) -> String {
  "Attempted to apply the operator overridden by the Java method\n\(signature),\nbut it produced the following error:\n\(message)"
}

private func createJavaOverrideError(_ signature: String, _ message: String) -> TlaEvaluationError {
  TlaEvaluationError(formatJavaOverrideError(signature, message))
}

func checkJavaArity(_ builtin: Builtin, _ signature: String) -> Builtin {
  let copy = builtin.copy()
  copy.signature = signature
  copy.evaluate = { args, context in
    if args.length == builtin.arity { return try builtin.evaluate(args, context) }
    let result =
      signature.firstMatch(of: #/([A-Za-z0-9_]+) [^\s]+\(/#).map { String($0.1) } ?? "undefined"
    if builtin.arity == 0 {
      throw createJavaOverrideError(
        signature,
        "cannot convert MethodHandle()\(result) to (Value[])Value")
    }
    throw createJavaOverrideError(
      signature,
      args.length == 0
        ? "handle's method type (IValue[])\(result) but found ()Value"
        : "array is not of length \(builtin.arity)")
  }
  return copy
}

func getJavaFailure(
  _ builtin: Builtin, _ signature: String, _ error: any Error, _ depth: Int
) throws -> any Error {
  guard error is TlaEvaluationError || error is TlaOutOfMemoryError,
    !(error is TlaEndOfInputError), !(error is TlaCorruptTraceError),
    let error = error as? TlaError
  else { return error }
  let isFingerprinted = isFingerprintedSince(depth)
  if let sets = setTrace.sets { sets.items.removeLast(max(0, sets.length - depth)) }
  let isWrapped = builtin.isLazy || !(error is TlaModuleError) || isFingerprinted
  if !isWrapped { return error }
  // TLC's MethodValue#eval rethrows a FingerprintException from the method as a TLCRuntimeException.
  if setTrace.callStack != nil { setTrace.callStack?.fingerprint = nil }
  // TLC's MethodValue#eval reports a NullPointerException as an EvalException and any other failure through Assert.
  let message = try error.message
  if error is TlaNullPointerError {
    return TlaModuleError(formatJavaOverrideError(signature, message))
  }
  return createJavaOverrideError(signature, message)
}

func overrideWithJava(_ builtin: Builtin, _ signature: String) -> Builtin {
  let evaluate = builtin.evaluate
  let evaluateUnary = builtin.evaluateUnary
  let evaluateBinary = builtin.evaluateBinary
  let copy = builtin.copy()
  copy.evaluate = { args, context in
    let depth = setTrace.sets?.length ?? 0
    do {
      return try evaluate(args, context)
    } catch {
      throw try getJavaFailure(builtin, signature, error, depth)
    }
  }
  copy.evaluateUnary = evaluateUnary.map { evaluateUnary in
    { (value: Value) throws -> Value in
      let depth = setTrace.sets?.length ?? 0
      do {
        return try evaluateUnary(value)
      } catch {
        throw try getJavaFailure(builtin, signature, error, depth)
      }
    }
  }
  copy.evaluateBinary = evaluateBinary.map { evaluateBinary in
    { (left: Value, right: Value) throws -> Value in
      let depth = setTrace.sets?.length ?? 0
      do {
        return try evaluateBinary(left, right)
      } catch {
        throw try getJavaFailure(builtin, signature, error, depth)
      }
    }
  }
  return checkJavaArity(copy, signature)
}

func getJavaInteger(_ value: Value, _ signature: String) throws -> Int {
  guard case .number(let number) = value else {
    throw createJavaOverrideError(
      signature,
      "Cannot cast tlc2.value.impl.\(getJavaClassName(value)) to tlc2.value.impl.IntValue")
  }
  return number
}

func getJavaSignature(_ module: String, _ method: String, _ result: String, _ arity: Int) -> String
{
  let parameters = Array(repeating: "tlc2.value.impl.IntValue", count: arity)
    .joined(separator: ",")
  return
    "public static tlc2.value.impl.\(result) tlc2.module.\(module).\(method)(\(parameters))"
}

func defineArithmetic(
  _ module: String, _ name: String, _ method: String,
  _ compute: @escaping (Int, Int) throws -> Int
) -> Builtin {
  let signature = getJavaSignature(module, method, "IntValue", 2)
  return checkJavaArity(
    defineBinary(name) { left, right in
      // TLC's MethodHandle casts the last argument first.
      let rightNumber = try getJavaInteger(right, signature)
      let leftNumber = try getJavaInteger(left, signature)
      let result = try compute(leftNumber, rightNumber)
      if isOutOfRange(result) { throw createOverflowError("\(leftNumber)\(name)\(rightNumber)") }
      return .number(result)
    },
    signature)
}

private func getIntegerArgument(_ value: Value, _ position: String, _ name: String) throws -> Int {
  guard case .number(let number) = value else {
    throw TlaModuleError(
      "The \(position) argument of \(name) should be an integer, but instead it is:\n\(prettyPrint(try formatValue(value)))"
    )
  }
  return number
}

func defineComparison(
  _ name: String, _ compare: @escaping (Int, Int) -> Bool, _ errorName: String? = nil
) -> Builtin {
  let errorName = errorName ?? name
  return defineBinary(name) { left, right in
    .boolean(
      compare(
        try getIntegerArgument(left, "first", errorName),
        try getIntegerArgument(right, "second", errorName)))
  }
}

func defineLazyOperator(
  _ name: String, _ arity: Int, _ evaluate: @escaping (ValueArray, Context?) throws -> Value
) -> Builtin {
  let builtin = defineStateOperator(name, arity, evaluate)
  let copy = builtin.copy()
  copy.isLazy = true
  return copy
}

func getThunk(_ args: ValueArray, _ index: Int, _ name: String) throws -> () throws -> Value {
  let argument = try getOperator(args, index, name)
  return { try argument.call(ValueArray()) }
}
