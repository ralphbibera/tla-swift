import Foundation
@testable import TLA

func obIx(_ index: Int) -> Expr {
  Expr(.ix(index))
}

func obInternal(_ builtin: ObligationBuiltin) -> Expr {
  Expr(.internal(builtin))
}

func obApply(_ operatorExpr: Expr, _ args: [Expr]) -> Expr {
  Expr(.apply(operatorExpr, args))
}

func obLambda(_ params: [String], _ body: Expr) -> Expr {
  Expr(
    .lambda(
      params.map { ObligationParam(name: $0, shape: 0, location: nil) },
      body))
}

func obQuant(
  _ quantifier: ObligationQuantifier, _ bounds: [ObligationBound], _ body: Expr
) -> Expr {
  Expr(.quant(quantifier, bounds, body))
}

func obBound(
  _ name: String, _ level: ObligationLevel, domain: Expr? = nil
) -> ObligationBound {
  ObligationBound(
    name: name, level: level,
    domain: domain.map { .domain($0) } ?? .noDomain, location: nil)
}

func obFresh(_ name: String, _ level: ObligationLevel, shape: Int = 0) -> Hyp {
  getFresh(name, level, shape: shape)
}

func obRender(_ expression: Expr) -> String {
  renderDoc(printExpression([], expression))
}
