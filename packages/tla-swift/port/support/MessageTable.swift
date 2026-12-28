/// tla-ts src/tlc/messages.ts: the codes and the coded message templates.

enum MessageCode {
  static let general = 1000
  static let outOfMemory = 1001
  static let outOfMemoryTooManyInit = 1002
  static let stackOverflow = 1005
  static let commandLineError = 1102
  static let initialState = 2102
  static let nestedExpression = 2103
  static let assumptionFalse = 2104
  static let assumptionEvaluationError = 2105
  static let unchangedVariableChanged = 2143
  static let exceptAppliedToUnknownField = 2144
  static let fingerprintFailed = 2147
  static let initialStateIncomplete = 2106
  static let invariantViolatedInitial = 2107
  static let incompleteSuccessor = 2109
  static let propertyViolatedInitial = 2108
  static let invariantViolatedBehavior = 2110
  static let invariantEvaluationFailed = 2111
  static let actionPropertyViolatedBehavior = 2112
  static let actionPropertyEvaluationFailed = 2113
  static let deadlockReached = 2114
  static let temporalPropertyViolated = 2116
  static let noInitialStates = 2118
  static let errorState = 2120
  static let behaviorUpToThisPoint = 2121
  static let backToState = 2122
  static let reporterDied = 2124
  static let subscriptUndetermined = 2139
  static let subscriptMissingVariable = 2140
  static let constantLevelInvariant = 2149
  static let javaOverrideLoaded = 2168
  static let parsingFailedWithDetail = 2171
  static let starting = 2185
  static let modelChecking = 2187
  static let simulating = 2188
  static let finished = 2186
  static let traceSpecWritten = 2501
  static let traceSpecFailed = 2502
  static let computingInit = 2189
  static let initGenerated1 = 2190
  static let initGenerated2 = 2191
  static let checkingTemporal = 2192
  static let success = 2193
  static let searchDepth = 2194
  static let stats = 2199
  static let progress = 2200
  static let coverageStart = 2201
  static let coverageEnd = 2202
  static let coverageValue = 2221
  static let depthFirstStats = 2204
  static let depthFirstLevel = 2205
  static let depthFirstProgress = 2206
  static let depthFirstInitGenerated = 2208
  static let simulationProgress = 2209
  static let simulationStats = 2210
  static let temporalBranches = 2212
  static let statePrint1 = 2216
  static let statePrint2 = 2217
  static let statePrint3 = 2218
  static let sanyFinished = 2219
  static let startingSany = 2220
  static let stateLevelProperty = 2255
  static let noInitialStatesInModel = 2256
  static let version = 2262
  static let depthFirstModelChecking = 2271
  static let noSpecificationButProperty = 2257
  static let fairnessTautology = 2258
  static let noFairnessButProperty = 2259
  static let counterExample = 2264
  static let checkingTemporalEnd = 2267
  static let stateGraphOutdegree = 2268
  static let computingInitProgress = 2269
  static let livenessSymmetry = 2279
  static let livenessConstraints = 2284
  static let symmetrySetTooSmall = 2300
  static let javaOverrideMismatch = 2400
  static let postconditionFalse = 2404
  static let postconditionFailed = 2405
  static let coverageNext = 2772
  static let coverageInit = 2773
  static let coverageProperty = 2774
  static let coverageValueCost = 2775
  static let coverageEndOverhead = 2777
  static let coverageConstraint = 2778
  static let coverageVariable = 2779
  static let possibleUnwitnessed = 2780
  static let parsingFailed = 3002
  static let configFileError = 5001
  static let moduleOverrideStdout = 20000
}

let outOfMemoryMessage =
  "Java ran out of memory.  Running Java with a larger memory allocation\npool (heap) may fix this.  But it won't help if some state has an enormous\nnumber of successor states, or if TLC must compute the value of a huge set."

let tooManyInitMessage = "Out Of Memory. There are probably too many initial states."

let missingInit174 =
  "The configuration file did not specify the initial state predicate.\nCan also be caused by trying to run TLC on a specification from\na module imported with a parameterized INSTANCE statement."

let codedMessages: [(code: Int, template: String, isEvalException: Bool)] = [
  (1005, stackOverflowMessage, false),
  (1001, outOfMemoryMessage, false),
  (
    1000,
    "In evaluating TLCExt!Trace, the state is not completely specified yet (variable%1% %2% undefined).",
    false
  ),
  (1000, "Could not find operator: %1% in module: %2%", false),
  (2117, "Failed to recover the next state from its fingerprint.", true),
  (2123, "Failed to recover the initial state from its fingerprint.", true),
  (2132, "The first argument of Assert evaluated to FALSE; the second argument was:\n%1%", true),
  (2143, "The variable %1% was changed while it is specified as UNCHANGED at\n%2%", false),
  (2144, "The EXCEPT was applied to non-existing fields of the value at\n%1%", false),
  (2145, "TLCGet(%1%) was undefined.", true),
  (
    2154,
    "Attempted to apply the operator overridden by the Java method\n%1%,\nbut it produced the following error:\n%2%",
    false
  ),
  (
    2148,
    "The action formula A appearing in a WF_v(A) or SF_v(A) operator does not specify the primed value of the variable %1% occurring in the state formula v.\n",
    false
  ),
  (2155, "Attempted to compare %1% with the value\n%2%", true),
  (2158, "Attempted to check if the value:\n%1%\nis an element of %2%.", true),
  (
    2157, "Attempted to apply TransitiveClosure to a set containing\nthe following value:\n%1%",
    true
  ),
  (2156, "TLC supports at most %1% model values, but model value %2% exceeds this limit.", false),
  (2156, "tla-swift can't recover a model check from the checkpoint in %1%.", false),
  (2165, "Choose can only deal with numbers up to %1%", false),
  (2169, "The %1% argument of %2% should be a %3%, but instead it is:\n%4%", true),
  // Deviation from TLC: MP's template for 2170 ends in %1 rather than %1%, so TLC prints "%1" where it means the location of the pattern.
  (2170, "Argument mismatch in operator application.%1%", false),
  (2171, "Parsing or semantic analysis failed.%1%", false),
  (2172, tooManyStatesMessage, false),
  (2176, "Applying %1% to the following value,\nwhich is not %2%:\n%3%", true),
  (
    2177, "Attempted to apply BagUnion to the following set, whose\nelement is not a bag:\n%1%",
    true
  ),
  (2178, "Overflow when computing %1%", false),
  (2179, #"The second argument of \div is 0."#, true),
  (2180, "0^0 is undefined.", true),
  (2181, "Attempted to compute cardinality of the value\n%1%", true),
  (2182, "Evaluating an expression of the form %1% when s is not a %2%:\n%3%", true),
  (
    2183,
    "The %1% argument of %2% must be in the domain of its %3% argument:\n%4%\n, but instead it is\n%5%",
    true
  ),
  (2184, "Attempted to apply %1% to the empty sequence.", true),
  (2115, "No next state actions defined to generate successor states from.", false),
  (
    2146,
    "The invariant %1% is not a state predicate (one with no primes or temporal operators).%2%",
    false
  ),
  (2213, "TLC cannot handle the temporal formula %1%", false),
  (2214, "Temporal formulas containing actions must be of forms <>[]A or []<>A.", false),
  (2215, "TLC expected a %1% value, but did not find one. %2%", false),
  (2222, "The constant parameter %1% is not assigned a value by the configuration file.", false),
  (
    2223,
    "In the configuration file, the identifier %1% appears\non the right-hand side of a <- after already appearing on the\nleft-hand side of one.",
    false
  ),
  (2224, "The configuration file substitutes for %1% with the undefined identifier %2%.", false),
  (
    2225, "The configuration file substitutes for %1% with %2% of different number of arguments.",
    false
  ),
  (
    2226, "In the configuration file, the identifier %1% does not appear in the specification.",
    false
  ),
  (2227, "The configuration file cannot specify both INIT/NEXT and SPECIFICATION fields.", false),
  (2228, "TLC requires %1% not to take any argument.", false),
  (2228, "TLC requires %1% not to take any argument, but one was given: %2%", false),
  (
    2229, "The %1% %2% specified in the configuration file\nis not defined in the specification.",
    false
  ),
  (2230, "The %1% of %2% is equal to %3%", false),
  (2231, "The configuration file did not specify the initial state predicate.", false),
  (2231, missingInit174, false),
  (2232, "The configuration file did not specify the next state predicate.", false),
  (2233, "The %1% %2% cannot be a constant.", false),
  (2234, "The operator %1% cannot take any argument.", false),
  (2235, "The operator %1% is not defined in the spec.", false),
  (2236, "The operator %1%, which equals %2%,\ncannot be used as a %3%", false),
  (2237, "The spec is trivially false because %1% is false.", false),
  (2238, "TLC cannot handle subscript %1%", false),
  (2239, "TLC cannot handle this conjunct of the spec:\n%1%", false),
  (
    2240,
    "The specification contains more than one conjunct of the form [][Next]_v,\nbut TLC can handle only specifications with one next-state relation.",
    false
  ),
  (2241, "The property %1% is not correctly defined.", false),
  (2242, "The arity of the operator %1% is inconsistent in the configuration file.", false),
  (2244, "TLC can't handle real numbers.\n%1%", false),
  (
    2245, "In the configuration file, the module name %1% is not a module in the specification.",
    false
  ),
  (2247, "In computing %1%, TLC expected a %2% expression,\nbut instead found %3%.\n%4%", false),
  (2248, "In computing %1%, TLC expected a %2% expression,\nbut didn't find one.\n%3%", false),
  (2260, "In computing ENABLED, TLC encountered a temporal formula (%1%).\n%2%", false),
  (
    2261, "TLC encountered a temporal formula (%1%) when evaluating a predicate or action.\n%2%",
    false
  ),
  (2265, "TLC can't handle a number this big.\n%1%", false),
  (2266, "The %1% argument of %2% should be an %3%, but instead it is:\n%4%", true),
  (
    2272,
    "The formula %1% at %2% is an action-level formula (i.e., it contains no temporal operators). Only temporal-level (or state-level) formulas are allowed under PROPERTY or PROPERTIES. To check that action %1% holds in *every* step of the behavior, define a temporal property: Let A be the formula at %2%; rewrite A as [][A]_v, where v is a state function (typically the tuple of variables) (compare page 90 of Specifying Systems at https://lamport.azurewebsites.net/tla/book.html).",
    false
  ),
  (
    2273,
    #"The formula %1% at %2% is an action-level formula (i.e., it contains no temporal operators). Only temporal-level (or state-level) formulas are allowed under PROPERTY or PROPERTIES. To check that action %1% holds in *every* step of the behavior, define a temporal property by applying the "always" temporal operator ([]) to the formula at %2% (compare page 90 of Specifying Systems at https://lamport.azurewebsites.net/tla/book.html)."#,
    false
  ),
  (
    2274,
    #"The formula %1% at %2% is an action-level formula (i.e., it contains no temporal operators). Only temporal-level (or state-level) formulas are allowed under PROPERTY or PROPERTIES. To check that infinitely many %1% steps occur, define a temporal property by applying the "always eventually" temporal operator combination ([]<>) to the formula at %2% (compare page 91 of Specifying Systems at https://lamport.azurewebsites.net/tla/book.html)."#,
    false
  ),
  (2280, "In evaluation, the identifier %1% is either undefined or not an operator.\n%2%", false),
  (2281, "The configuration file substitutes constant %1% with non-constant %2%%3%", false),
  (2283, "The argument of %1% should be a %2%, but instead it is:\n%3%", true),
  (
    5003,
    "TLC found an error in the configuration file at line %1%\nThe keyword %2% was not followed by an identifier.",
    false
  ),
  (
    5004,
    "TLC found an error in the configuration file at line %1%\nThe keyword %2% appeared twice.",
    false
  ),
  (
    5005,
    "TLC found an error in the configuration file at line %1%\nExpected an identifier after %2%.",
    false
  ),
  (
    5006,
    "TLC found an error in the configuration file at line %1%\nIt was expecting %2%, but did not find it.",
    false
  ),
  (5007, "TLC found an error in the configuration file:\n%1%", false),
  (5002, "TLC found an error in the configuration file at line %1%\n", false),
  (2250, "A state predicate was evaluated to a non-boolean value.", false),
  (2252, "Encountered an action predicate that's not a boolean.", false),
  (2253, "Temporal formula is a tautology (its negation is unsatisfiable).", false),
  (
    2301,
    "TLC does not support temporal existential, nor universal, quantification over state variables.",
    false
  ),
]
