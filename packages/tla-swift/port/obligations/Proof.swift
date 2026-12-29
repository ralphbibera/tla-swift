/// tla-ts src/obligations/proof.ts

func getStepName(_ step: StepNumber) -> String {
  switch step {
  case .named(let level, let label, _): return "<\(level)>\(label)"
  case .unnamed(let level, _): return "<\(level)>"
  }
}

func getUnique(_ counter: Counter) -> Int {
  counter.value &+= 1
  return counter.value
}
