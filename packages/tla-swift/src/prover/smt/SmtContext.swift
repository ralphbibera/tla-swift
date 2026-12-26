import Foundation

struct SmtPreResolved {
  let resolved: String
  let boundNames: [String]
}

func preResolveStaticFormula(_ formula: String) -> SmtPreResolved {
  SmtPreResolved(resolved: formula, boundNames: [])
}
