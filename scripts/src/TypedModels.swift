/// Random models for the comparison of the typed engine with the general engine.

struct TypedModel {
  let source: String
  let configuration: String
}

private func stringExpression(_ random: inout SeededRandom) -> String {
  random.choice([#""a""#, #""b""#, #""c""#])
}

private func condition(_ random: inout SeededRandom, _ quantifier: Bool) -> String {
  var options = [
    "n < 3", "n = 0", "b", "~b", #"w = "a""#, #"w /= "b""#, "r.a <= 1",
    "r.a = 0", "f[0] = 0", "f[1] = 1", #"0 \in s"#, #"1 \in s"#,
    "s /= {}", #"\A x \in s: x \in 0..1"#,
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
  ]
  if quantifier {
    choices.append("(n + k) % 3")
  }
  return random.choice(choices)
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
    "s",
  ])
}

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
    + "  /\\ \(nextInitS)"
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
  let nextExpr =
    #"Next == \/ "# + (0..<branchCount).map { "A" + String($0 + 1) }.joined(separator: #" \/ "#)
  let source =
    "---- MODULE M ----\n"
    + "EXTENDS Integers\n"
    + "VARIABLES n, b, w, r, f, s\n"
    + initText + "\n\n"
    + branches.joined(separator: "\n\n") + "\n\n"
    + nextExpr + "\n\n"
    + invariant + "\n"
    + "====\n"
  return TypedModel(source: source, configuration: "INIT Init\nNEXT Next\nINVARIANT Inv\n")
}
