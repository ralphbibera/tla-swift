/// tla-ts src/standard-definitions.ts, and src/levels.ts, lines 414-428 and 447-517

// levels.ts, lines 414-428
func createSignature(_ name: String, _ level: Int, _ maxLevels: [Int], _ weights: [Int])
  -> OperatorLevels
{
  let nonLeibniz = OrderedSet<Int>(weights.enumerated().filter { $0.element == 0 }.map(\.offset))
  return OperatorLevels(
    createData(level), name: name, formals: [], maxLevels: maxLevels, weights: weights,
    minMaxLevels: [], conditions: OrderedSet<String>(), nonLeibniz: nonLeibniz)
}

// levels.ts, lines 447-517
private let coreSignatureList: [(String, Int, [Int], [Int])] = [
  ("=", 0, [2, 2], [1, 1]),
  ("#", 0, [2, 2], [1, 1]),
  ("\\in", 0, [2, 2], [1, 1]),
  ("\\notin", 0, [2, 2], [1, 1]),
  ("\\subseteq", 0, [2, 2], [1, 1]),
  ("\\cup", 0, [2, 2], [1, 1]),
  ("\\cap", 0, [2, 2], [1, 1]),
  ("\\", 0, [2, 2], [1, 1]),
  ("=>", 0, [3, 3], [1, 1]),
  ("<=>", 0, [3, 3], [1, 1]),
  ("/\\", 0, [3, 3], [1, 1]),
  ("\\/", 0, [3, 3], [1, 1]),
  ("~", 0, [3], [1]),
  ("SUBSET", 0, [2], [1]),
  ("UNION", 0, [2], [1]),
  ("DOMAIN", 0, [2], [1]),
  ("~>", 3, [3, 3], [0, 0]),
  ("-+->", 3, [3, 3], [0, 0]),
  ("\\cdot", 2, [2, 2], [0, 0]),
  ("TRUE", 0, [], []),
  ("FALSE", 0, [], []),
  ("BOOLEAN", 0, [], []),
  ("STRING", 0, [], []),
]

nonisolated(unsafe) let coreSignatures: OrderedMap<String, OperatorLevels> = {
  let map = OrderedMap<String, OperatorLevels>()
  for signature in coreSignatureList {
    map.set(signature.0, createSignature(signature.0, signature.1, signature.2, signature.3))
  }
  return map
}()

nonisolated(unsafe) let primeLevels = createSignature("'", 2, [1], [0])
nonisolated(unsafe) let unchangedLevels = createSignature("UNCHANGED", 2, [1], [0])
nonisolated(unsafe) let enabledLevels = createSignature("ENABLED", 1, [2], [0])
nonisolated(unsafe) let alwaysLevels = createSignature("[]", 3, [3], [0])
nonisolated(unsafe) let eventuallyLevels = createSignature("<>", 3, [3], [0])
nonisolated(unsafe) let andLevels = createSignature("$ConjList", 0, [3], [1])
nonisolated(unsafe) let orLevels = createSignature("$DisjList", 0, [3], [1])
nonisolated(unsafe) let ifLevels = createSignature("$IfThenElse", 0, [3], [1])
nonisolated(unsafe) let caseLevels = createSignature("$Case", 0, [3], [1])
nonisolated(unsafe) let forallLevels = createSignature("$BoundedForall", 0, [3], [1])
nonisolated(unsafe) let existsLevels = createSignature("$BoundedExists", 0, [3], [1])
nonisolated(unsafe) let unboundedForallLevels = createSignature("$UnboundedForall", 0, [3], [1])
nonisolated(unsafe) let unboundedExistsLevels = createSignature("$UnboundedExists", 0, [3], [1])
nonisolated(unsafe) let temporalForallLevels = createSignature("$TemporalForall", 3, [3], [0])
nonisolated(unsafe) let temporalExistsLevels = createSignature("$TemporalExists", 3, [3], [0])
nonisolated(unsafe) let boundedChooseLevels = createSignature("$BoundedChoose", 0, [2], [1])
nonisolated(unsafe) let unboundedChooseLevels = createSignature("$UnboundedChoose", 0, [2], [1])
nonisolated(unsafe) let setEnumerateLevels = createSignature("$SetEnumerate", 0, [2], [1])
nonisolated(unsafe) let tupleLevels = createSignature("$Tuple", 0, [2], [1])
nonisolated(unsafe) let setOfFcnsLevels = createSignature("$SetOfFcns", 0, [2], [1])
nonisolated(unsafe) let cartesianProdLevels = createSignature("$CartesianProd", 0, [2], [1])
nonisolated(unsafe) let subsetOfLevels = createSignature("$SubsetOf", 0, [2], [1])
nonisolated(unsafe) let setOfAllLevels = createSignature("$SetOfAll", 0, [2], [1])
nonisolated(unsafe) let fcnConstructorLevels = createSignature("$FcnConstructor", 0, [3], [1])
nonisolated(unsafe) let rcdConstructorLevels = createSignature("$RcdConstructor", 0, [3], [1])
nonisolated(unsafe) let setOfRcdsLevels = createSignature("$SetOfRcds", 0, [2], [1])
nonisolated(unsafe) let exceptLevels = createSignature("$Except", 0, [2], [1])
nonisolated(unsafe) let pairLevels = createSignature("$Pair", 0, [3], [1])
nonisolated(unsafe) let seqLevels = createSignature("$Seq", 0, [2], [1])
nonisolated(unsafe) let applyLevels = createSignature("$FcnApply", 0, [2, 2], [1, 1])
nonisolated(unsafe) let selectLevels = createSignature("$RcdSelect", 0, [2, 0], [1, 1])
nonisolated(unsafe) let squareActLevels = createSignature("$SquareAct", 2, [2, 1], [0, 0])
nonisolated(unsafe) let angleActLevels = createSignature("$AngleAct", 2, [2, 1], [0, 0])
nonisolated(unsafe) let wfLevels = createSignature("$WF", 3, [1, 2], [0, 0])
nonisolated(unsafe) let sfLevels = createSignature("$SF", 3, [1, 2], [0, 0])

func getSignatureLevels(_ name: String) -> OperatorLevels? {
  coreSignatures.get(name) ?? standardLevels.get(name)
}

// standard-definitions.ts
private struct Signature {
  let name: String
  let level: Int
  let arities: [Int]
  let maxLevels: [Int]
  let weights: [Int]
  var minMaxLevels: [[Int]] = []
  var conditions: [String] = []
}

private let signatures: [Signature] = [
  Signature(name: "Nat", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "+", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "-", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "*", level: 0, arities: [0, 0], maxLevels: [3, 3], weights: [0, 0]),
  Signature(name: "^", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "<", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: ">", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "<=", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: ">=", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "%", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "\\div", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "..", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "Int", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "-.", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "Seq", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "Len", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "\\o", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "Append", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "Head", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "Tail", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(
    name: "SubSeq", level: 0, arities: [0, 0, 0], maxLevels: [2, 2, 2], weights: [1, 1, 1]),
  Signature(
    name: "SelectSeq", level: 0, arities: [0, 1], maxLevels: [2, 2], weights: [1, 1],
    minMaxLevels: [], conditions: ["1,0,0"]),
  Signature(name: "IsFiniteSet", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "Cardinality", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "IsABag", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "BagToSet", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "SetToBag", level: 0, arities: [0], maxLevels: [3], weights: [1]),
  Signature(name: "BagIn", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "EmptyBag", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "\\oplus", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "\\ominus", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "BagUnion", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "\\sqsubseteq", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "BagOfAll", level: 0, arities: [1, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "BagCardinality", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "CopiesIn", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "Print", level: 0, arities: [0, 0], maxLevels: [3, 3], weights: [0, 1]),
  Signature(name: "PrintT", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(name: "Assert", level: 0, arities: [0, 0], maxLevels: [2, 3], weights: [1, 0]),
  Signature(name: "JavaTime", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "TLCGet", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(name: "TLCSet", level: 0, arities: [0, 0], maxLevels: [3, 3], weights: [0, 0]),
  Signature(name: ":>", level: 0, arities: [0, 0], maxLevels: [2, 3], weights: [1, 1]),
  Signature(name: "@@", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "Permutations", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(
    name: "SortSeq", level: 0, arities: [0, 2], maxLevels: [2, 2], weights: [1, 1],
    minMaxLevels: [], conditions: ["1,0,0", "1,0,1"]),
  Signature(name: "RandomElement", level: 0, arities: [0], maxLevels: [3], weights: [1]),
  Signature(name: "Any", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "ToString", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "TLCEval", level: 0, arities: [0], maxLevels: [3], weights: [1]),
  Signature(name: "AssertEq", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(name: "AssertError", level: 0, arities: [0, 0], maxLevels: [2, 3], weights: [1, 0]),
  Signature(
    name: "TLCGetOrDefault", level: 0, arities: [0, 0], maxLevels: [3, 3], weights: [0, 0]),
  Signature(
    name: "TLCGetAndSet", level: 0, arities: [0, 2, 0, 0], maxLevels: [3, 3, 3, 3],
    weights: [0, 0, 0, 0], minMaxLevels: [], conditions: ["1,2,1"]),
  Signature(name: "Trace", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "CounterExample", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "ToTrace", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(name: "TLCModelValue", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "TLCDefer", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(name: "TLCNoOp", level: 0, arities: [0], maxLevels: [3], weights: [1]),
  Signature(name: "PickSuccessor", level: 0, arities: [0], maxLevels: [3], weights: [1]),
  Signature(name: "TLCCache", level: 0, arities: [0, 0], maxLevels: [3, 3], weights: [1, 0]),
  Signature(name: "TLCFP", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(name: "TLCEvalDefinition", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(name: "ToJson", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "ToJsonArray", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "ToJsonObject", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(
    name: "JsonSerialize", level: 0, arities: [0, 0], maxLevels: [3, 3], weights: [0, 0]),
  Signature(name: "JsonDeserialize", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(
    name: "ndJsonSerialize", level: 0, arities: [0, 0], maxLevels: [3, 3], weights: [0, 0]),
  Signature(name: "ndJsonDeserialize", level: 0, arities: [0], maxLevels: [3], weights: [0]),
  Signature(name: "RandomSubset", level: 0, arities: [0, 0], maxLevels: [2, 2], weights: [1, 1]),
  Signature(
    name: "RandomSetOfSubsets", level: 0, arities: [0, 0, 0], maxLevels: [2, 3, 2],
    weights: [1, 0, 1]),
  Signature(name: "_Track", level: 0, arities: [0, 0], maxLevels: [3, 2], weights: [0, 0]),
  Signature(name: "_Counts", level: 0, arities: [], maxLevels: [], weights: []),
  Signature(name: "_CheckName", level: 0, arities: [0], maxLevels: [2], weights: [1]),
  Signature(name: "_PrintCounts", level: 0, arities: [], maxLevels: [], weights: []),
]

nonisolated(unsafe) let standardLevels: OrderedMap<String, OperatorLevels> = {
  let map = OrderedMap<String, OperatorLevels>()
  for signature in signatures {
    map.set(
      signature.name,
      OperatorLevels(
        createData(signature.level),
        name: signature.name,
        formals: signature.arities.enumerated().map {
          OperatorParam(name: "$\($0.offset)", arity: $0.element)
        },
        maxLevels: signature.maxLevels,
        weights: signature.weights,
        minMaxLevels: signature.minMaxLevels,
        conditions: OrderedSet<String>(signature.conditions),
        nonLeibniz: OrderedSet<Int>()))
  }
  return map
}()

private let ranges: [(module: String, names: [String: [Int]])] = [
  (
    "Naturals",
    [
      "Nat": [14, 1, 14, 16],
      "+": [15, 1, 15, 19],
      "-": [17, 1, 17, 33],
      "*": [18, 1, 18, 17],
      "^": [19, 1, 19, 19],
      "<": [20, 1, 20, 19],
      ">": [21, 1, 21, 19],
      "<=": [22, 1, 22, 19],
      ">=": [23, 1, 23, 19],
      "%": [33, 1, 33, 20],
      "\\div": [34, 1, 34, 20],
      "..": [35, 1, 35, 20],
    ]
  ),
  (
    "Integers",
    [
      "Int": [18, 1, 18, 12],
      "-.": [22, 1, 22, 13],
    ]
  ),
  (
    "Sequences",
    [
      "Seq": [20, 1, 20, 41],
      "Len": [25, 1, 25, 44],
      "\\o": [30, 1, 31, 76],
      "Append": [36, 1, 36, 26],
      "Head": [41, 1, 41, 15],
      "Tail": [42, 1, 42, 61],
      "SubSeq": [48, 1, 48, 50],
      "SelectSeq": [53, 1, 65, 14],
    ]
  ),
  (
    "FiniteSets",
    [
      "IsFiniteSet": [14, 1, 19, 68],
      "Cardinality": [21, 1, 27, 11],
    ]
  ),
  (
    "Bags",
    [
      "IsABag": [20, 1, 24, 41],
      "BagToSet": [26, 1, 26, 23],
      "SetToBag": [31, 1, 31, 30],
      "BagIn": [36, 1, 36, 31],
      "EmptyBag": [41, 1, 41, 24],
      "\\oplus": [43, 1, 49, 46],
      "\\ominus": [51, 1, 60, 50],
      "BagUnion": [74, 1, 79, 58],
      "\\sqsubseteq": [81, 1, 87, 42],
      "BagOfAll": [122, 1, 130, 66],
      "BagCardinality": [132, 1, 138, 8],
      "CopiesIn": [140, 1, 145, 33],
    ]
  ),
  (
    "TLC",
    [
      "Print": [17, 1, 17, 22],
      "PrintT": [18, 1, 18, 19],
      "Assert": [24, 1, 25, 54],
      "JavaTime": [26, 1, 26, 32],
      "TLCGet": [80, 1, 80, 28],
      "TLCSet": [81, 1, 81, 20],
      ":>": [83, 1, 83, 27],
      "@@": [84, 1, 85, 50],
      "Permutations": [86, 1, 87, 54],
      "SortSeq": [93, 1, 97, 40],
      "RandomElement": [115, 1, 115, 41],
      "Any": [124, 1, 124, 22],
      "ToString": [126, 1, 126, 58],
      "TLCEval": [150, 1, 150, 15],
    ]
  ),
  (
    "TLCExt",
    [
      "AssertEq": [14, 1, 20, 14],
      "AssertError": [23, 1, 26, 72],
      "TLCGetOrDefault": [30, 1, 31, 17],
      "TLCGetAndSet": [33, 1, 35, 57],
      "Trace": [41, 1, 57, 6],
      "CounterExample": [61, 1, 75, 8],
      "ToTrace": [77, 1, 87, 12],
      "TLCModelValue": [91, 1, 120, 29],
      "TLCDefer": [122, 1, 134, 6],
      "TLCNoOp": [138, 1, 145, 5],
      "PickSuccessor": [148, 1, 162, 37],
      "TLCCache": [166, 1, 173, 12],
      "TLCFP": [175, 1, 181, 24],
      "TLCEvalDefinition": [185, 1, 190, 6],
    ]
  ),
  (
    "Randomization",
    [
      "RandomSubset": [30, 1, 30, 64],
      "RandomSetOfSubsets": [48, 1, 49, 67],
    ]
  ),
  (
    "Json",
    [
      "ToJson": [46, 1, 55, 37],
      "ToJsonArray": [57, 1, 64, 42],
      "ToJsonObject": [66, 1, 73, 43],
      "JsonSerialize": [75, 1, 80, 6],
      "JsonDeserialize": [82, 1, 87, 19],
      "ndJsonSerialize": [89, 1, 95, 6],
      "ndJsonDeserialize": [97, 1, 103, 19],
    ]
  ),
  (
    "_Possible",
    [
      "_Track": [10, 1, 17, 38],
      "_Counts": [24, 1, 30, 14],
      "_CheckName": [32, 1, 35, 35],
      "_PrintCounts": [37, 1, 37, 31],
    ]
  ),
]

private let tlcGetAllLineCount = 6

func getStandardModule(_ name: String) -> String? {
  ranges.first { $0.names[name] != nil }?.module
}

func getStandardRange(_ module: String, _ name: String, _ version: TlcVersion) -> SourceRange? {
  guard let range = ranges.first(where: { $0.module == module })?.names[name] else { return nil }
  let shift =
    version.rawValue == "1.7.4" && module == "TLC" && range[0] >= 80
    ? 1 - tlcGetAllLineCount
    : 0
  return SourceRange(
    module: module,
    start: Point(line: range[0] + shift, column: range[1]),
    end: Point(line: range[2] + shift, column: range[3]))
}
