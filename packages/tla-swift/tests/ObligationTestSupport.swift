import Foundation

@testable import TLA

func obIx(_ index: Int) -> Expr {
  Expr(.ix(index))
}

func obInternal(_ builtin: ProofBuiltin) -> Expr {
  Expr(.internal(builtin))
}

func obApply(_ operatorExpr: Expr, _ args: [Expr]) -> Expr {
  Expr(.apply(operator: operatorExpr, args: args))
}

func obLambda(_ params: [String], _ body: Expr) -> Expr {
  Expr(
    .lambda(
      params: params.map { ProofParam(name: $0, shape: 0, location: nil) },
      body: body))
}

func obQuant(
  _ quantifier: ProofQuantifier, _ bounds: [ProofBound], _ body: Expr
) -> Expr {
  Expr(.quant(quantifier, bounds: bounds, body: body))
}

func obBound(
  _ name: String, _ level: ProofLevel, domain: Expr? = nil
) -> ProofBound {
  ProofBound(
    name: name, level: level,
    domain: domain.map { .domain($0) } ?? .noDomain, location: nil)
}

func obFresh(_ name: String, _ level: ProofLevel, shape: Int = 0) -> Hyp {
  getFresh(name, level, shape)
}

func obRender(_ expression: Expr) throws -> String {
  renderDoc(try printExpression([], expression))
}
