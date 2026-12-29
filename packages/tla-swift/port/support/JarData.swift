/// tla-ts src/tlc/jar-data.ts

let sanyOperatorSynonyms: [[String]] = [
  ["\\lnot", "~", "\\neg", "¬"],
  ["[]", "□"],
  ["<>", "◇"],
  ["\\land", "/\\", "∧"],
  ["\\lor", "\\/", "∨"],
  ["\\equiv", "<=>", "≡", "⇔"],
  ["/=", "#", "≠"],
  ["\\leq", "<=", "=<", "≤"],
  ["\\geq", ">=", "≥"],
  ["\\times", "\\X", "×"],
  ["\\intersect", "\\cap", "∩"],
  ["\\union", "\\cup", "∪"],
  ["\\o", "\\circ", "∘"],
  ["\\oplus", "(+)", "⊕"],
  ["\\ominus", "(-)", "⊖"],
  ["\\odot", "(.)", "⊙"],
  ["\\oslash", "(/)", "⊘"],
  ["\\otimes", "(\\X)", "⊗"],
  ["\\approx", "≈"],
  [":=", "≔"],
  ["\\asymp", "≍"],
  ["\\bigcirc", "◯"],
  ["::=", "⩴"],
  ["\\bullet", "●"],
  ["\\cdot", "⋅"],
  ["\\cong", "≅"],
  ["\\div", "÷"],
  ["\\doteq", "≐"],
  ["..", "‥"],
  ["...", "…"],
  ["!!", "‼"],
  ["\\gg", "≫"],
  ["=>", "⇒"],
  ["\\in", "∈"],
  ["=|", "⫤"],
  ["~>", "↝"],
  ["\\ll", "≪"],
  ["-|", "⊣"],
  ["\\notin", "∉"],
  ["-+->", "⇸"],
  ["\\prec", "≺"],
  ["\\preceq", "⪯"],
  ["\\propto", "∝"],
  ["??", "⁇"],
  ["|=", "⊨"],
  ["|-", "⊢"],
  ["\\sim", "∼"],
  ["\\simeq", "≃"],
  ["\\sqcap", "⊓"],
  ["\\sqcup", "⊔"],
  ["\\sqsubset", "⊏"],
  ["\\sqsubseteq", "⊑"],
  ["\\sqsupset", "⊐"],
  ["\\sqsupseteq", "⊒"],
  ["\\star", "⋆"],
  ["\\subset", "⊂"],
  ["\\subseteq", "⊆"],
  ["\\succ", "≻"],
  ["\\succeq", "⪰"],
  ["\\supset", "⊃"],
  ["\\supseteq", "⊇"],
  ["\\uplus", "⊎"],
  ["||", "‖"],
  ["\\wr", "≀"],
  ["^+", "⁺"],
]

private let synonyms: [String: String] = {
  var synonyms: [String: String] = [:]
  for names in sanyOperatorSynonyms {
    for synonym in names.dropFirst() { synonyms[synonym] = names[0] }
  }
  return synonyms
}()

func resolveSynonym(_ name: String) -> String {
  name.split(separator: "!", omittingEmptySubsequences: false)
    .map { synonyms[String($0)] ?? ($0 == "~" ? "\\lnot" : String($0)) }
    .joined(separator: "!")
}

let sanyBuiltins: [String] = [
  "STRING",
  "FALSE",
  "TRUE",
  "BOOLEAN",
  "=",
  "/=",
  ".",
  "'",
  "\\lnot",
  "\\neg",
  "\\land",
  "\\lor",
  "\\equiv",
  "=>",
  "SUBSET",
  "UNION",
  "DOMAIN",
  "\\subseteq",
  "\\in",
  "\\notin",
  "\\",
  "\\intersect",
  "\\union",
  "\\times",
  "~>",
  "[]",
  "<>",
  "ENABLED",
  "UNCHANGED",
  "\\cdot",
  "-+->",
  "$AngleAct",
  "$BoundedChoose",
  "$BoundedExists",
  "$BoundedForall",
  "$CartesianProd",
  "$Case",
  "$ConjList",
  "$DisjList",
  "$Except",
  "$FcnApply",
  "$FcnConstructor",
  "$IfThenElse",
  "$NonRecursiveFcnSpec",
  "$Pair",
  "$RcdConstructor",
  "$RcdSelect",
  "$RecursiveFcnSpec",
  "$Seq",
  "$SetEnumerate",
  "$SetOfAll",
  "$SetOfFcns",
  "$SetOfRcds",
  "$SF",
  "$SquareAct",
  "$SubsetOf",
  "$TemporalExists",
  "$TemporalForall",
  "$TemporalWhile",
  "$Tuple",
  "$UnboundedChoose",
  "$UnboundedExists",
  "$UnboundedForall",
  "$WF",
  "$Nop",
  "$Qed",
  "$Pfcase",
  "$Have",
  "$Take",
  "$Pick",
  "$Witness",
  "$Suffices",
]

let tlcStartupStrings: [String] = [
  "STRING",
  "FALSE",
  "TRUE",
  "BOOLEAN",
  "=",
  "/=",
  ".",
  "'",
  "\\lnot",
  "\\neg",
  "\\land",
  "\\lor",
  "\\equiv",
  "=>",
  "SUBSET",
  "UNION",
  "DOMAIN",
  "\\subseteq",
  "\\in",
  "\\notin",
  "\\",
  "\\intersect",
  "\\union",
  "\\times",
  "~>",
  "[]",
  "<>",
  "ENABLED",
  "UNCHANGED",
  "\\cdot",
  "-+->",
  "$AngleAct",
  "$BoundedChoose",
  "$BoundedExists",
  "$BoundedForall",
  "$CartesianProd",
  "$Case",
  "$ConjList",
  "$DisjList",
  "$Except",
  "$FcnApply",
  "$FcnConstructor",
  "$IfThenElse",
  "$NonRecursiveFcnSpec",
  "$Pair",
  "$RcdConstructor",
  "$RcdSelect",
  "$RecursiveFcnSpec",
  "$Seq",
  "$SetEnumerate",
  "$SetOfAll",
  "$SetOfFcns",
  "$SetOfRcds",
  "$SF",
  "$SquareAct",
  "$SubsetOf",
  "$TemporalExists",
  "$TemporalForall",
  "$TemporalWhile",
  "$Tuple",
  "$UnboundedChoose",
  "$UnboundedExists",
  "$UnboundedForall",
  "$WF",
  "$Nop",
  "$Qed",
  "$Pfcase",
  "$Have",
  "$Take",
  "$Pick",
  "$Witness",
  "$Suffices",
  "***I do not exist***",
  "--TLA+ BUILTINS--",
  "Formal_0",
  "Formal_1",
  "Formal_2",
  "[",
  "^",
  "/",
  "*",
  "-",
  "-.",
  "+",
  "^+",
  "^*",
  "^#",
  "<",
  "\\leq",
  ">",
  "\\geq",
  "...",
  "..",
  "|",
  "||",
  "&&",
  "&",
  "$$",
  "$",
  "??",
  "%%",
  "%",
  "##",
  "++",
  "--",
  "**",
  "//",
  "^^",
  "@@",
  "!!",
  "|-",
  "|=",
  "-|",
  "=|",
  "<:",
  ":>",
  ":=",
  "::=",
  "\\oplus",
  "\\ominus",
  "\\odot",
  "\\oslash",
  "\\otimes",
  "\\uplus",
  "\\sqcap",
  "\\sqcup",
  "\\div",
  "\\wr",
  "\\star",
  "\\o",
  "\\bigcirc",
  "\\bullet",
  "\\prec",
  "\\succ",
  "\\preceq",
  "\\succeq",
  "\\sim",
  "\\simeq",
  "\\ll",
  "\\gg",
  "\\asymp",
  "\\subset",
  "\\supset",
  "\\supseteq",
  "\\approx",
  "\\cong",
  "\\sqsubset",
  "\\sqsubseteq",
  "\\sqsupset",
  "\\sqsupseteq",
  "\\doteq",
  "\\propto",
  "~",
  "¬",
  "□",
  "◇",
  "/\\",
  "∧",
  "\\/",
  "∨",
  "<=>",
  "≡",
  "⇔",
  "#",
  "≠",
  "<=",
  "=<",
  "≤",
  ">=",
  "≥",
  "\\X",
  "×",
  "\\cap",
  "∩",
  "\\cup",
  "∪",
  "\\circ",
  "∘",
  "(+)",
  "⊕",
  "(-)",
  "⊖",
  "(.)",
  "⊙",
  "(/)",
  "⊘",
  "(\\X)",
  "⊗",
  "≈",
  "≔",
  "≍",
  "◯",
  "⩴",
  "●",
  "⋅",
  "≅",
  "÷",
  "≐",
  "‥",
  "…",
  "‼",
  "≫",
  "⇒",
  "∈",
  "⫤",
  "↝",
  "≪",
  "⊣",
  "∉",
  "⇸",
  "≺",
  "⪯",
  "∝",
  "⁇",
  "⊨",
  "⊢",
  "∼",
  "≃",
  "⊓",
  "⊔",
  "⊏",
  "⊑",
  "⊐",
  "⊒",
  "⋆",
  "⊂",
  "⊆",
  "≻",
  "⪰",
  "⊃",
  "⊇",
  "⊎",
  "‖",
  "≀",
  "⁺",
  "@",
]

let tlcRuntimeStrings: [String] = [
  "exit",
  "pause",
  "config",
  "spec",
  "coverage",
  "action",
  "install",
  "id",
  "behavior",
  "all",
  "mode",
  "deadlock",
  "seed",
  "fingerprint",
  "worker",
  "traces",
  "depth",
  "aril",
  "sched",
  "revision",
  "timestamp",
  "date",
  "count",
  "tag",
  "calver",
  "impliedinits",
  "impliedactions",
  "invariants",
  "impliedtemporals",
  "temporals",
  "actions",
  "inits",
  "variables",
  "actionconstraints",
  "constraints",
  "stats",
  "duration",
  "generated",
  "diameter",
  "distinct",
  "initial",
  "queue",
  "retries",
  "distinctvalues",
  "levelmean",
  "levelvariance",
]

let tlcRecordStrings: [String] = [
  "beginLine",
  "beginColumn",
  "endLine",
  "endColumn",
  "module",
  "name",
  "location",
  "context",
  "parameters",
  "_action",
]

let sanyNodeNames: [String] = [
  "Not a node",
  "N_ActDecl",
  "N_ActionExpr",
  "N_AssumeDecl",
  "N_AssumeProve",
  "N_Assumption",
  "N_BeginModule",
  "N_Body",
  "N_BoundedQuant",
  "N_Case",
  "N_CaseArm",
  "N_CaseStatement",
  "N_ChooseStatement",
  "N_ConjItem",
  "N_ConjList",
  "N_ConsDecl",
  "N_DisjItem",
  "N_DisjList",
  "N_EndModule",
  "N_Except",
  "N_ExceptComponent",
  "N_ExceptSpec",
  "N_Times",
  "N_Extends",
  "N_FairnessExpr",
  "N_FcnAppl",
  "N_FcnConst",
  "N_FieldSet",
  "N_FieldVal",
  "N_FunctionDefinition",
  "N_FunctionParam",
  "N_GeneralId",
  "N_GenInfixOp",
  "N_GenNonExpPrefixOp",
  "N_GenPostfixOp",
  "N_GenPrefixOp",
  "N_IdentDecl",
  "N_Real",
  "N_IdentifierTuple",
  "N_IdentLHS",
  "N_IdPrefix",
  "N_IdPrefixElement",
  "N_IfThenElse",
  "N_InfixDecl",
  "N_InfixExpr",
  "N_InfixLHS",
  "N_InfixOp",
  "N_InnerProof",
  "N_Instance",
  "N_NonLocalInstance",
  "N_Integer",
  "N_LeafProof",
  "N_LetDefinitions",
  "N_LetIn",
  "N_MaybeBound",
  "N_Module",
  "N_ModuleDefinition",
  "N_NonExpPrefixOp",
  "N_Number",
  "N_NumberedAssumeProve",
  "N_OpApplication",
  "N_OpArgs",
  "N_OperatorDefinition",
  "N_OtherArm",
  "N_ParamDecl",
  "N_ParamDeclaration",
  "N_ParenExpr",
  "N_PostfixDecl",
  "N_PostfixExpr",
  "N_PostfixLHS",
  "N_PostfixOp",
  "N_PrefixDecl",
  "N_PrefixExpr",
  "N_PrefixLHS",
  "N_PrefixOp",
  "N_Proof",
  "N_ProofLet",
  "N_ProofName",
  "N_ProofStatement",
  "N_ProofStep",
  "N_QEDStep",
  "N_QuantBound",
  "N_RcdConstructor",
  "N_RecordComponent",
  "N_SetEnumerate",
  "N_SetOfAll",
  "N_SetOfFcns",
  "N_SetOfRcds",
  "N_String",
  "N_SubsetOf",
  "N_Substitution",
  "N_TempDecl",
  "N_Theorem",
  "N_Tuple",
  "N_UnBoundedOrBoundedChoose",
  "N_UnboundedQuant",
  "N_VariableDeclaration",
  "Token =",
  "Token \\in",
  "N_NewSymb",
  "N_Lambda",
  "N_Recursive",
  "N_Label",
  "N_StructOp",
  "N_NumerableStep",
  "N_TerminalProof",
  "N_UseOrHide",
  "N_NonExprBody",
  "N_DefStep",
  "N_HaveStep",
  "N_TakeStep",
  "N_WitnessStep",
  "N_PickStep",
  "N_CaseStep",
  "N_AssertStep",
]

/// The signature of the Java method of each operator, by module.
nonisolated(unsafe) let tlcJavaMethods = OrderedMap<String, OrderedMap<String, String>>([
  (
    key: "Bags",
    value: OrderedMap<String, String>([
      (key: "EmptyBag", value: "public static tlc2.value.impl.Value tlc2.module.Bags.EmptyBag()"),
      (
        key: "IsABag",
        value: "public static tlc2.value.IBoolValue tlc2.module.Bags.IsABag(tlc2.value.impl.Value)"
      ),
      (
        key: "BagCardinality",
        value:
          "public static tlc2.value.impl.IntValue tlc2.module.Bags.BagCardinality(tlc2.value.impl.Value)"
      ),
      (
        key: "BagIn",
        value:
          "public static tlc2.value.IBoolValue tlc2.module.Bags.BagIn(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "CopiesIn",
        value:
          "public static tlc2.value.impl.IntValue tlc2.module.Bags.CopiesIn(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "\\oplus",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Bags.BagCup(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "\\ominus",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Bags.BagDiff(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "BagUnion",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Bags.BagUnion(tlc2.value.impl.Value)"
      ),
      (
        key: "\\sqsubseteq",
        value:
          "public static tlc2.value.IBoolValue tlc2.module.Bags.SqSubseteq(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "BagOfAll",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Bags.BagOfAll(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "BagToSet",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Bags.BagToSet(tlc2.value.impl.Value)"
      ),
      (
        key: "SetToBag",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Bags.SetToBag(tlc2.value.impl.Value)"
      ),
    ])
  ),
  (
    key: "FiniteSets",
    value: OrderedMap<String, String>([
      (
        key: "IsFiniteSet",
        value:
          "public static tlc2.value.IBoolValue tlc2.module.FiniteSets.IsFiniteSet(tlc2.value.impl.Value)"
      ),
      (
        key: "Cardinality",
        value:
          "public static tlc2.value.impl.IntValue tlc2.module.FiniteSets.Cardinality(tlc2.value.impl.Value)"
      ),
    ])
  ),
  (
    key: "Sequences",
    value: OrderedMap<String, String>([
      (
        key: "Seq",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Sequences.Seq(tlc2.value.impl.Value)"
      ),
      (
        key: "Len",
        value:
          "public static tlc2.value.impl.IntValue tlc2.module.Sequences.Len(tlc2.value.impl.Value)"
      ),
      (
        key: "Head",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Sequences.Head(tlc2.value.impl.Value)"
      ),
      (
        key: "Tail",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Sequences.Tail(tlc2.value.impl.Value)"
      ),
      (
        key: "Append",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Sequences.Append(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "\\o",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Sequences.Concat(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "SubSeq",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Sequences.SubSeq(tlc2.value.impl.Value,tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "SelectSeq",
        value:
          "public static tlc2.value.impl.Value tlc2.module.Sequences.SelectSeq(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
    ])
  ),
  (
    key: "TLC",
    value: OrderedMap<String, String>([
      (
        key: "Print",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLC.Print(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "PrintT",
        value: "public static tlc2.value.impl.Value tlc2.module.TLC.PrintT(tlc2.value.impl.Value)"
      ),
      (
        key: "ToString",
        value: "public static tlc2.value.impl.Value tlc2.module.TLC.ToString(tlc2.value.impl.Value)"
      ),
      (
        key: "Assert",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLC.Assert(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (key: "JavaTime", value: "public static tlc2.value.impl.Value tlc2.module.TLC.JavaTime()"),
      (
        key: ":>",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLC.MakeFcn(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "@@",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLC.CombineFcn(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "SortSeq",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLC.SortSeq(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
      (
        key: "Permutations",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLC.Permutations(tlc2.value.impl.Value)"
      ),
      (
        key: "RandomElement",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLC.RandomElement(tlc2.value.impl.Value)"
      ),
      (key: "Any", value: "public static tlc2.value.impl.Value tlc2.module.TLC.Any()"),
      (
        key: "TLCEval",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCEval.tlcEval(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      ),
    ])
  ),
  (
    key: "TLCExt",
    value: OrderedMap<String, String>([
      (
        key: "AssertError",
        value:
          "public static synchronized tlc2.value.impl.Value tlc2.module.TLCExt.assertError(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      ),
      (
        key: "PickSuccessor",
        value:
          "public static synchronized tlc2.value.impl.Value tlc2.module.TLCExt.pickSuccessor(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      ),
      (
        key: "ToTrace",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCExt.lassoOrdinal(tlc2.value.impl.Value)"
      ),
      (
        key: "CounterExample",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCExt.error(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel) throws java.io.IOException"
      ),
      (
        key: "Trace",
        value:
          "public static tlc2.value.impl.TupleValue tlc2.module.TLCExt.getTrace(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel) throws java.io.IOException"
      ),
      (
        key: "TLCDefer",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCExt.tlcDefer(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      ),
      (
        key: "TLCNoOp",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCExt.tlcNoOp(tlc2.value.impl.Value)"
      ),
      (
        key: "TLCModelValue",
        value:
          "public static synchronized tlc2.value.impl.Value tlc2.module.TLCExt.tlcModelValue(tlc2.value.impl.Value)"
      ),
      (
        key: "TLCCache",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCExt.tlcEval2(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      ),
      (
        key: "TLCFP",
        value:
          "public static synchronized tlc2.value.impl.IntValue tlc2.module.TLCExt.tlcFingerprint(tlc2.value.impl.Value)"
      ),
      (
        key: "TLCEvalDefinition",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCExt.tlcDefByName(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      ),
      (
        key: "TLCGetOrDefault",
        value:
          "public static tlc2.value.impl.Value tlc2.module.TLCExt.tlcGetOrDefault(tlc2.value.impl.Value,tlc2.value.impl.Value)"
      ),
    ])
  ),
])
