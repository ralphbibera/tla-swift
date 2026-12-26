struct BuiltinOperator {
  let name: String
  let arity: Int
  let level: Int
  let maxLevels: [Int]?
  let weights: [Int]?
}

let BUILTIN_OPERATORS: [BuiltinOperator] = [
  BuiltinOperator(name: "STRING", arity: 0, level: 0, maxLevels: [], weights: []),
  BuiltinOperator(name: "FALSE", arity: 0, level: 0, maxLevels: [], weights: []),
  BuiltinOperator(name: "TRUE", arity: 0, level: 0, maxLevels: [], weights: []),
  BuiltinOperator(name: "BOOLEAN", arity: 0, level: 0, maxLevels: [], weights: []),
  BuiltinOperator(name: "=", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "/=", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: ".", arity: 2, level: 0, maxLevels: nil, weights: nil),
  BuiltinOperator(name: "'", arity: 1, level: 2, maxLevels: [1], weights: [0]),
  BuiltinOperator(name: "\\lnot", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "\\neg", arity: 1, level: 0, maxLevels: nil, weights: nil),
  BuiltinOperator(name: "\\land", arity: 2, level: 0, maxLevels: [3, 3], weights: [1, 1]),
  BuiltinOperator(name: "\\lor", arity: 2, level: 0, maxLevels: [3, 3], weights: [1, 1]),
  BuiltinOperator(name: "\\equiv", arity: 2, level: 0, maxLevels: [3, 3], weights: [1, 1]),
  BuiltinOperator(name: "=>", arity: 2, level: 0, maxLevels: [3, 3], weights: [1, 1]),
  BuiltinOperator(name: "SUBSET", arity: 1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "UNION", arity: 1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "DOMAIN", arity: 1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "\\subseteq", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "\\in", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "\\notin", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "\\", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "\\intersect", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "\\union", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "\\times", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "~>", arity: 2, level: 3, maxLevels: [3, 3], weights: [0, 0]),
  BuiltinOperator(name: "[]", arity: 1, level: 3, maxLevels: [3], weights: [0]),
  BuiltinOperator(name: "<>", arity: 1, level: 3, maxLevels: [3], weights: [0]),
  BuiltinOperator(name: "ENABLED", arity: 1, level: 1, maxLevels: [2], weights: [0]),
  BuiltinOperator(name: "UNCHANGED", arity: 1, level: 2, maxLevels: [1], weights: [0]),
  BuiltinOperator(name: "\\cdot", arity: 2, level: 2, maxLevels: [2, 2], weights: [0, 0]),
  BuiltinOperator(name: "-+->", arity: 2, level: 3, maxLevels: [3, 3], weights: [0, 0]),
  BuiltinOperator(name: "$AngleAct", arity: 2, level: 2, maxLevels: [2, 1], weights: [0, 0]),
  BuiltinOperator(name: "$BoundedChoose", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$BoundedExists", arity: -1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$BoundedForall", arity: -1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$CartesianProd", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$Case", arity: -1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$ConjList", arity: -1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$DisjList", arity: -1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Except", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$FcnApply", arity: 2, level: 0, maxLevels: [2, 2], weights: [1, 1]),
  BuiltinOperator(name: "$FcnConstructor", arity: -1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$IfThenElse", arity: 3, level: 0, maxLevels: [3, 3, 3], weights: [1, 1, 1]),
  BuiltinOperator(name: "$NonRecursiveFcnSpec", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Pair", arity: 2, level: 0, maxLevels: [3, 3], weights: [1, 1]),
  BuiltinOperator(name: "$RcdConstructor", arity: -1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$RcdSelect", arity: 2, level: 0, maxLevels: [2, 0], weights: [1, 1]),
  BuiltinOperator(name: "$RecursiveFcnSpec", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Seq", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$SetEnumerate", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$SetOfAll", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$SetOfFcns", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$SetOfRcds", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$SF", arity: 2, level: 3, maxLevels: [1, 2], weights: [0, 0]),
  BuiltinOperator(name: "$SquareAct", arity: 2, level: 2, maxLevels: [2, 1], weights: [0, 0]),
  BuiltinOperator(name: "$SubsetOf", arity: 1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$TemporalExists", arity: 1, level: 3, maxLevels: [3], weights: [0]),
  BuiltinOperator(name: "$TemporalForall", arity: 1, level: 3, maxLevels: [3], weights: [0]),
  BuiltinOperator(name: "$TemporalWhile", arity: 2, level: 3, maxLevels: [3, 3], weights: [0, 0]),
  BuiltinOperator(name: "$Tuple", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$UnboundedChoose", arity: 1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$UnboundedExists", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$UnboundedForall", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$WF", arity: 2, level: 3, maxLevels: [1, 2], weights: [0, 0]),
  BuiltinOperator(name: "$Nop", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Qed", arity: 0, level: 0, maxLevels: [], weights: []),
  BuiltinOperator(name: "$Pfcase", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Have", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Take", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Pick", arity: 1, level: 0, maxLevels: [3], weights: [1]),
  BuiltinOperator(name: "$Witness", arity: -1, level: 0, maxLevels: [2], weights: [1]),
  BuiltinOperator(name: "$Suffices", arity: 1, level: 0, maxLevels: [3], weights: [1]),
]

let BUILTIN_LOCATION = SanyLocation(
  file: "--TLA+ BUILTINS--", beginLine: 0, beginColumn: 0, endLine: 0, endColumn: 0)

func createBuiltins(_ getId: () -> Int) -> [OpDefNode] {
  BUILTIN_OPERATORS.map { builtin in
    let id = getId()
    let params: [FormalParamNode]? =
      builtin.arity < 0
      ? nil
      : (0..<builtin.arity).map { index in
        FormalParamNode(
          id: getId(), name: "Formal_\(index)", arity: 0, location: nil)
      }
    let isLevelSet = builtin.maxLevels != nil && builtin.weights != nil
    let isLeibnizArg = builtin.weights?.map { $0 > 0 }
    let node = OpDefNode(
      id: id, name: builtin.name, arity: builtin.arity, params: params, body: nil,
      location: BUILTIN_LOCATION, module: nil)
    node.defKind = .builtIn
    node.levelChecked = isLevelSet ? 99 : 0
    node.level = builtin.level
    node.weights = builtin.arity < 0
      ? Array((builtin.weights ?? []).prefix(1))
      : (builtin.weights ?? [])
    node.isLeibnizArg = isLevelSet ? isLeibnizArg : nil
    node.isLeibniz = isLeibnizArg?.allSatisfy { $0 } ?? true
    node.maxLevels = builtin.arity < 0
      ? Array((builtin.maxLevels ?? []).prefix(1))
      : (builtin.maxLevels ?? [])
    return node
  }
}
