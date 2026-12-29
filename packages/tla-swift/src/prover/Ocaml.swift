/// tla-ts src/prover/ocaml.ts

typealias OcamlCompareValue = AxiomArgument

func compareValues(_ left: OcamlCompareValue, _ right: OcamlCompareValue) -> Int {
  switch (left, right) {
  case (.number(let a), .number(let b)):
    let (difference, overflow) = a.subtractingReportingOverflow(b)
    return overflow ? (a < b ? -1 : 1) : difference
  case (.bigint(let a), .bigint(let b)):
    return a < b ? -1 : a > b ? 1 : 0
  case (.string(let a), .string(let b)):
    return compareNames(a, b)
  case (.array(let a), .array(let b)):
    let index = a.indices.first { $0 >= b.count || compareValues(a[$0], b[$0]) != 0 }
    guard let index else { return a.count - b.count }
    return index >= b.count ? 1 : compareValues(a[index], b[index])
  default:
    return 0
  }
}
