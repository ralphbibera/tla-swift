/// tla-ts src/sany/builtins.ts

/// Name, arity, level, maximum levels and weights.
let builtinOperators: [(String, Int, Int, [Int]?, [Int]?)] = [
  ("STRING", 0, 0, [], []),
  ("FALSE", 0, 0, [], []),
  ("TRUE", 0, 0, [], []),
  ("BOOLEAN", 0, 0, [], []),
  ("=", 2, 0, [2, 2], [1, 1]),
  ("/=", 2, 0, [2, 2], [1, 1]),
  (".", 2, 0, nil, nil),
  ("'", 1, 2, [1], [0]),
  ("\\lnot", 1, 0, [3], [1]),
  ("\\neg", 1, 0, nil, nil),
  ("\\land", 2, 0, [3, 3], [1, 1]),
  ("\\lor", 2, 0, [3, 3], [1, 1]),
  ("\\equiv", 2, 0, [3, 3], [1, 1]),
  ("=>", 2, 0, [3, 3], [1, 1]),
  ("SUBSET", 1, 0, [2], [1]),
  ("UNION", 1, 0, [2], [1]),
  ("DOMAIN", 1, 0, [2], [1]),
  ("\\subseteq", 2, 0, [2, 2], [1, 1]),
  ("\\in", 2, 0, [2, 2], [1, 1]),
  ("\\notin", 2, 0, [2, 2], [1, 1]),
  ("\\", 2, 0, [2, 2], [1, 1]),
  ("\\intersect", 2, 0, [2, 2], [1, 1]),
  ("\\union", 2, 0, [2, 2], [1, 1]),
  ("\\times", 2, 0, [2, 2], [1, 1]),
  ("~>", 2, 3, [3, 3], [0, 0]),
  ("[]", 1, 3, [3], [0]),
  ("<>", 1, 3, [3], [0]),
  ("ENABLED", 1, 1, [2], [0]),
  ("UNCHANGED", 1, 2, [1], [0]),
  ("\\cdot", 2, 2, [2, 2], [0, 0]),
  ("-+->", 2, 3, [3, 3], [0, 0]),
  ("$AngleAct", 2, 2, [2, 1], [0, 0]),
  ("$BoundedChoose", -1, 0, [2], [1]),
  ("$BoundedExists", -1, 0, [3], [1]),
  ("$BoundedForall", -1, 0, [3], [1]),
  ("$CartesianProd", -1, 0, [2], [1]),
  ("$Case", -1, 0, [3], [1]),
  ("$ConjList", -1, 0, [3], [1]),
  ("$DisjList", -1, 0, [3], [1]),
  ("$Except", -1, 0, [2], [1]),
  ("$FcnApply", 2, 0, [2, 2], [1, 1]),
  ("$FcnConstructor", -1, 0, [3], [1]),
  ("$IfThenElse", 3, 0, [3, 3, 3], [1, 1, 1]),
  ("$NonRecursiveFcnSpec", 1, 0, [3], [1]),
  ("$Pair", 2, 0, [3, 3], [1, 1]),
  ("$RcdConstructor", -1, 0, [3], [1]),
  ("$RcdSelect", 2, 0, [2, 0], [1, 1]),
  ("$RecursiveFcnSpec", 1, 0, [3], [1]),
  ("$Seq", -1, 0, [2], [1]),
  ("$SetEnumerate", -1, 0, [2], [1]),
  ("$SetOfAll", -1, 0, [2], [1]),
  ("$SetOfFcns", -1, 0, [2], [1]),
  ("$SetOfRcds", -1, 0, [2], [1]),
  ("$SF", 2, 3, [1, 2], [0, 0]),
  ("$SquareAct", 2, 2, [2, 1], [0, 0]),
  ("$SubsetOf", 1, 0, [2], [1]),
  ("$TemporalExists", 1, 3, [3], [0]),
  ("$TemporalForall", 1, 3, [3], [0]),
  ("$TemporalWhile", 2, 3, [3, 3], [0, 0]),
  ("$Tuple", -1, 0, [2], [1]),
  ("$UnboundedChoose", 1, 0, [2], [1]),
  ("$UnboundedExists", 1, 0, [3], [1]),
  ("$UnboundedForall", 1, 0, [3], [1]),
  ("$WF", 2, 3, [1, 2], [0, 0]),
  ("$Nop", 1, 0, [3], [1]),
  ("$Qed", 0, 0, [], []),
  ("$Pfcase", 1, 0, [3], [1]),
  ("$Have", 1, 0, [3], [1]),
  ("$Take", 1, 0, [3], [1]),
  ("$Pick", 1, 0, [3], [1]),
  ("$Witness", -1, 0, [2], [1]),
  ("$Suffices", 1, 0, [3], [1]),
]

let sanyBuiltinLocation = SanyLocation(
  file: "--TLA+ BUILTINS--", beginLine: 0, beginColumn: 0, endLine: 0, endColumn: 0)

func createLevelFields(_ id: Int) -> LevelFields {
  LevelFields(
    id: id, levelChecked: 0, level: 0, levelParams: OrderedSet(), allParams: OrderedSet(),
    nonLeibnizParams: OrderedSet(), appliedParams: nil,
    requiredLeibnizArgs: sanyNoRequiredLeibnizArgs, argLevelParams: OrderedMap(),
    levelCorrect: true, levelConstraints: OrderedMap(), argLevelConstraints: OrderedMap())
}

// SANY's order: OpDefNode's constructor numbers each builtin, then its phony parameters.
func createBuiltins(_ getId: () -> Int) -> [OpDefNode] {
  builtinOperators.map { name, arity, level, maxLevels, weights in
    let fields = createLevelFields(getId())
    let params: [FormalParamNode]? =
      arity < 0
      ? nil
      : (0..<arity).map { index in
        FormalParamNode(
          fields: createLevelFields(getId()), name: "Formal_\(index)", arity: 0, location: nil)
      }
    let isLevelSet = maxLevels != nil && weights != nil
    let isLeibnizArg = weights?.map { $0 > 0 }
    fields.levelChecked = isLevelSet ? 99 : 0
    fields.level = level
    return OpDefNode(
      fields: fields, defKind: .builtIn, name: name, arity: arity, params: params, body: nil,
      isLocal: false, location: sanyBuiltinLocation, module: nil, source: nil, preComments: [],
      isDefined: true, inRecursive: false, inRecursiveSection: false, recursiveSection: -1,
      letInLevel: 0,
      weights: arity < 0 ? Array((weights ?? []).prefix(1)) : weights ?? [],
      isLeibnizArg: isLevelSet ? isLeibnizArg : nil,
      isLeibniz: isLeibnizArg?.allSatisfy { $0 } ?? true, opLevelCond: nil,
      maxLevels: arity < 0 ? Array((maxLevels ?? []).prefix(1)) : maxLevels ?? [],
      minMaxLevel: nil, labels: OrderedMap(), step: nil)
  }
}
