/// Random models for the comparison of the typed engine with the general engine.

struct TypedModel {
  let source: String
  let configuration: String
  /// The state where the typed engine has to hand over in one more run.
  let handover: String
  let workers: Int
}

private func stringExpression(_ random: inout SeededRandom) -> String {
  random.choice([#""a""#, #""b""#, #""c""#])
}

private func condition(_ random: inout SeededRandom, _ quantifier: Bool) -> String {
  var options = [
    "n < 3", "n = 0", "b", "~b", #"w = "a""#, #"w /= "b""#, "r.a <= 1",
    "r.a = 0", "f[0] = 0", "f[1] = 1", #"0 \in s"#, #"1 \in s"#,
    "s /= {}", #"\A x \in s: x \in 0..1"#,
    "Use(LAMBDA z : z < 2, n)", "Mix(=>, b, n < 2)", #"Mix(\in, n, s)"#,
  ]
  if quantifier {
    options.append("k = 0")
  }
  return random.choice(options)
}

private func intExpression(_ random: inout SeededRandom, _ quantifier: Bool) -> String {
  var choices = [
    "(n + 1) % 3",
    "(n + 2) % 3",
    "IF b THEN (n + 1) % 3 ELSE n",
    #"CHOOSE z \in 0..2 : z = (n + 1) % 3"#,
    "n",
    "Use(Up, n)",
    "Use(Shift, r.a)",
    "Deep(LAMBDA z : (z + n) % 3, r.a)",
    "Mix(+, n, 1) % 3",
    "Best(<<n, r.a, 1>>, LAMBDA z, y : z < y)",
    "Best(<<n, r.a, 1>>, >)",
  ]
  if quantifier {
    choices += ["(n + k) % 3", "Use(LAMBDA z : (z + k) % 3, n)"]
  }
  return random.choice(choices)
}

/// A part of the next-state relation that assigns nothing. Most have no typed form, and some fail in a later state.
private func readerExpression(_ random: inout SeededRandom) -> String {
  random.choice([
    #"[i \in 1..n |-> i] = <<1, 3>>"#,
    #"\E z \in s : [i \in 1..n |-> i] = <<z, z, z>>"#,
    #"LET t == [i \in 1..n |-> i + r.a] IN \E i \in 1..n : t[i] = 9"#,
    #"Assert([i \in 1..n |-> i] # <<1, 2>> \/ r.a # 2, "two") /\ FALSE"#,
    #"r.a = 2 /\ [i \in 1..n |-> i] = <<1>>"#,
    #"b /\ [i \in 1..n |-> i] = <<1, 2>> /\ f[n] = 0"#,
    "n > 9",
  ])
}

private func boolExpression(_ random: inout SeededRandom) -> String {
  random.choice([
    "~b", "IF n = 0 THEN ~b ELSE b", "n < 2", "n = 0", "b",
    #"IF w = "a" THEN TRUE ELSE FALSE"#,
  ])
}

private func stringAssignment(_ random: inout SeededRandom) -> String {
  let expression = stringExpression(&random)
  return random.choice([
    #"IF w = "a" THEN "b" ELSE IF w = "b" THEN "c" ELSE "a""#,
    expression,
    #"IF b THEN "a" ELSE w"#,
  ])
}

private func recordAssignment(_ random: inout SeededRandom) -> String {
  random.choice([
    "[r EXCEPT !.a = (r.a + 1) % 3]",
    #"[r EXCEPT !.c = IF w = "a" THEN "b" ELSE "a"]"#,
    "r",
  ])
}

private func functionAssignment(_ random: inout SeededRandom, _ quantifier: Bool) -> String {
  if quantifier && random.fraction() < 0.5 {
    return "[f EXCEPT ![k] = (f[k] + 1) % 2]"
  }
  return random.choice([
    "[f EXCEPT ![0] = (f[0] + 1) % 2]",
    "[f EXCEPT ![1] = IF b THEN 1 ELSE 0]",
    "f",
  ])
}

private func setAssignment(_ random: inout SeededRandom) -> String {
  random.choice([
    #"IF 0 \in s THEN s \ {0} ELSE s \cup {0}"#,
    #"IF 1 \in s THEN s \ {1} ELSE s \cup {1}"#,
    #"IF b THEN s \cup {0} ELSE s \ {0}"#,
    #"Mix(\cup, s, {0})"#,
    #"Use(LAMBDA z : z \ {n}, s)"#,
    "s",
  ])
}

/// What a model checks besides its invariant.
private struct ModelChecks {
  var definitions: [String] = []
  var configuration: [String] = []
}

private func generateChecks(_ random: inout SeededRandom, _ branchCount: Int) -> ModelChecks {
  var checks = ModelChecks()
  var specification = #"Init /\ [][Next]_vars"#
  let isSymmetric = random.fraction() < 0.2
  let isLive = !isSymmetric && random.fraction() < 0.5
  if isLive {
    let branch = "A" + String(random.integer(in: 1...branchCount))
    specification += random.choice([
      "", #" /\ WF_vars(Next)"#, #" /\ WF_vars(\#(branch))"#, #" /\ SF_vars(\#(branch))"#,
      #" /\ WF_vars(Next) /\ SF_vars(\#(branch))"#,
    ])
    let left = condition(&random, false)
    let right = condition(&random, false)
    checks.definitions.append(
      "Live == "
        + random.choice([
          "<>(\(left))", "[]<>(\(left))", "<>[](\(left))", "(\(left)) ~> (\(right))",
          "[](\(left)) \\/ <>(\(right))", "<>(n = 5)", "[]<>(\(left)) => <>(\(right))",
        ]))
    checks.configuration.append("PROPERTY Live")
  }
  if isSymmetric { checks.configuration.append("SYMMETRY Symmetry") }
  if random.fraction() < 0.3 {
    let step = random.choice([
      "n' # n => b", "r.a' >= r.a \\/ r.a' = 0", "s' # s", "~b => n' < 2", "n' \\in 0..2",
      "o' # o => n # n'",
    ])
    checks.definitions.append("Step == [][\(step)]_vars")
    checks.configuration.append("PROPERTY Step")
  }
  if random.fraction() < 0.3 {
    let limit = random.choice([
      "n < 2", "Cardinality(s) < 2", "r.a + n < 4", "Cardinality(q) < 2", "b \\/ n # 0", "n > 5",
    ])
    checks.definitions.append("Limit == \(limit)")
    checks.configuration.append("CONSTRAINT Limit")
  }
  if random.fraction() < 0.4 { checks.configuration.append("CHECK_DEADLOCK FALSE") }
  checks.definitions.append("Spec == \(specification)")
  return checks
}

/// Operators that take an operator, with two to give them.
private let operators = #"""
  Use(op(_), a) == op(a)
  Mix(op(_, _), a, c) == op(a, c)
  Deep(op(_), a) == Use(op, Use(LAMBDA m : op(m), a))
  Best(t, less(_, _)) == t[CHOOSE i \in 1..Len(t) : \A j \in 1..Len(t) : ~less(t[i], t[j])]
  Up(z) == (z + 1) % 3
  Shift(z) == (z + n) % 3
  Drop(z) == \E p \in z : q' = q \ {p} /\ o' = p

  """#

func generateModel(_ random: inout SeededRandom) -> TypedModel {
  let isDeadlocked = random.fraction() < 0.05
  let hasFalseInvariant = random.fraction() < 0.12
  _ = random.fraction()
  let branchCount = random.integer(in: 2...4)
  var branches: [String] = []
  for branchIndex in 0..<branchCount {
    let isQuantified = random.fraction() < 0.18
    var guards: [String] = []
    if isDeadlocked {
      guards.append("n = 99")
    } else if branchIndex == 0 {
      guards.append(#"b \/ ~b"#)
    } else {
      for _ in 0..<random.integer(in: 1...2) {
        guards.append(condition(&random, isQuantified))
      }
    }
    var lines: [String] = []
    let prefix: String
    if isQuantified {
      lines.append(#"  \E k \in 0..1:"#)
      prefix = "    "
    } else {
      prefix = "  "
    }
    for `guard` in guards {
      lines.append(prefix + #"/\ ("# + `guard` + ")")
    }
    let nextN = intExpression(&random, isQuantified)
    let nextB = boolExpression(&random)
    let nextW = stringAssignment(&random)
    let nextR = recordAssignment(&random)
    let nextF = functionAssignment(&random, isQuantified)
    let nextS = setAssignment(&random)
    let body = [
      "n' = (\(nextN))",
      "b' = (\(nextB))",
      "w' = (\(nextW))",
      "r' = (\(nextR))",
      "f' = (\(nextF))",
      "s' = (\(nextS))",
      random.choice([
        #"q' = q /\ o' = o"#, #"\E p \in P: q' = q \cup {p} /\ o' = p"#,
        #"\E p \in q: q' = q \ {p} /\ UNCHANGED o"#, #"q' = {o} /\ o' = o"#,
        #"q' = (IF Cardinality(q) = 0 THEN {o} ELSE q) /\ o' = o"#,
        #"q' = P \ q /\ o' \in P"#, "Use(Drop, P)",
      ]),
    ]
    for item in body {
      lines.append(prefix + #"/\ "# + item)
    }
    branches.append("A" + String(branchIndex + 1) + " ==\n" + lines.joined(separator: "\n"))
  }
  let nextInitN = random.choice(["n = 0", "n = 1"])
  let nextInitW = random.choice([#"w = "a""#, #"w = "b""#])
  let nextInitS = random.choice(["s = {0}", "s = {1}"])
  let initText =
    "Init ==\n"
    + "  /\\ \(nextInitN)\n"
    + "  /\\ b = TRUE\n"
    + "  /\\ \(nextInitW)\n"
    + #"  /\ r = [a |-> 0, c |-> "a"]"# + "\n"
    + #"  /\ f = [i \in 0..1 |-> 0]"# + "\n"
    + "  /\\ \(nextInitS)\n"
    + random.choice([#"  /\ q = {}"#, #"  /\ q \in SUBSET P"#, #"  /\ q = P"#]) + "\n"
    + #"  /\ o \in P"#
  let setConstraint = #"\A x \in s: x \in 0..1"#
  let invariant: String
  if hasFalseInvariant {
    invariant = random.choice([
      #"Inv == /\ (\#(setConstraint)) /\ ~(n = 2 /\ b = TRUE)"#,
      #"Inv == /\ (\#(setConstraint)) /\ s /= {0, 1}"#,
      #"Inv == /\ (\#(setConstraint)) /\ ~(w = "c" /\ r.a = 2)"#,
    ])
  } else {
    invariant = random.choice([
      #"Inv == (\#(setConstraint))"#,
      #"Inv == /\ (\#(setConstraint)) /\ n <= 2"#,
      #"Inv == /\ (\A x \in s: x \in 0..1) /\ ((n <= 2) \/ b)"#,
    ])
  }
  var parts = (0..<branchCount).map { "A" + String($0 + 1) }
  let reader = readerExpression(&random)
  for _ in 0..<random.integer(in: 0...2) {
    parts.insert("Read", at: random.integer(in: 0...parts.count))
  }
  let nextExpr = #"Next == \/ "# + parts.joined(separator: #" \/ "#)
  let checks = generateChecks(&random, branchCount)
  let source =
    "---- MODULE M ----\n"
    + "EXTENDS Integers, Sequences, FiniteSets, TLC\n"
    + "CONSTANT P\n"
    + "VARIABLES n, b, w, r, f, s, q, o\n"
    + "vars == <<n, b, w, r, f, s, q, o>>\n"
    + "Symmetry == Permutations(P)\n"
    + operators
    + initText + "\n\n"
    + branches.joined(separator: "\n\n") + "\n\n"
    + "Read == \(reader)\n"
    + nextExpr + "\n\n"
    + invariant + "\n"
    + checks.definitions.joined(separator: "\n") + "\n"
    + "====\n"
  let configuration =
    (["SPECIFICATION Spec", "INVARIANT Inv", "CONSTANT P = {p1, p2}"] + checks.configuration)
    .joined(separator: "\n") + "\n"
  let stop = random.choice([0, 1, 2, random.integer(in: 3...40)])
  return TypedModel(
    source: source, configuration: configuration,
    handover: random.choice(["init", "\(stop)", "\(stop)+", "\(stop)", "\(stop)+"]),
    workers: random.integer(in: 2...4))
}
