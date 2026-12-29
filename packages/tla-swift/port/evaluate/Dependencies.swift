/// tla-ts src/dependencies.ts

struct DefinitionFacts {
  let ids: OrderedMap<ObjectIdentifier, Int>
  /// The definition of each id.
  let definitions: [Definition]
  let rows: [UInt32]
  let words: Int
  let hasTlcEval: Bool
  let hasEffectful: Bool
  let getShownExcept: (_ definition: Definition) -> Bool?
  let isFastDeferrableStartup: (_ id: Int) -> Bool
  /// 0 = non-constant (skip at startup), 1 = deferrable constant, 2 = needs full check
  let getFastStartupStatus: (_ id: Int) -> Int
  let getLetEffects: (_ definition: Definition) -> UInt32?
  let getReplayedDefinitions: () -> [Definition]
  let isVaryingBody: (_ body: Expression) -> Bool
  let isStreamedBody: (_ body: Expression) -> Bool
}

/// The keys of EFFECT_FLAGS.
enum DefinitionEffect: String {
  case any, repeated, streamed, replayed, varying, reevaluated, rethrown, traced, leveled, tlcEval
  case nonPrintEffect
}
