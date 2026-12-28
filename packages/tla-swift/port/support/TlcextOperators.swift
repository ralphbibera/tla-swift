/// tla-ts src/tlc/tlcext-operators.ts

func createTlcRecord(_ fields: [(TlaString, Value)]) throws -> FunctionValue {
  try setFunctionClass(createWrittenFunction(fields.map { (.string($0.0), $0.1) }), .record)
}
