enum Code {
  static let systemStackOverflow = 1005
  static let systemOutOfMemory = 1001
  static let systemOutOfMemoryLiveness = 1003
  static let systemOutOfMemoryTooManyInit = 1002
  static let version = 2262
  static let ppFormatingValue = 2001
  static let ppParsingValue = 2000
  static let metadirExists = 2100
  static let metadirCanNotBeCreated = 2101
  static let initialState = 2102
  static let nestedExpression = 2103
  static let assumptionFalse = 2104
  static let postconditionFalse = 2404
  static let postconditionEvaluationError = 2405
  static let sanyStart = 2220
  static let sanyEnd = 2219
  static let assumptionEvaluationError = 2105
  static let stateNotCompletelySpecifiedInitial = 2106
  static let invariantViolatedInitial = 2107
  static let propertyViolatedInitial = 2108
  static let stateNotCompletelySpecifiedLive = 2148
  static let invariantViolatedBehavior = 2110
  static let invariantConstantLevel = 2149
  static let actionPropertyViolatedBehavior = 2112
  static let deadlockReached = 2114
  static let counterExample = 2264
  static let statesAndNoNextAction = 2115
  static let failedToRecoverNext = 2117
  static let failedToRecoverInit = 2123
  static let bug = 2128
  static let fingerprintException = 2147
  static let noStatesSatisfyingInit = 2118
  static let noStatesSatisfyingInitAndConstraint = 2256
  static let stringModuleNotFound = 2119
  static let errorState = 2120
  static let behaviorUpToThisPoint = 2121
  static let checkParamUsage = 3101
  static let checkParamMissingTlaModule = 3102
  static let checkParamExpectConfigFilename = 3100
  static let checkParamNeedToSpecifyConfigDir = 3103
  static let checkParamWorkerNumberRequired = 3104
  static let checkParamWorkerNumberTooSmall = 3105
  static let checkParamWorkerNumberRequired2 = 3106
  static let checkParamDepthRequired = 3107
  static let checkParamDepthRequired2 = 3108
  static let checkParamTraceRequired = 3109
  static let checkParamCovreageRequired = 3110
  static let checkParamCovreageRequired2 = 3111
  static let checkParamCovreageTooSmall = 3112
  static let checkParamTooManyInputFiles = 3114
  static let parsingFailed = 3002
  static let parsingFailed2 = 2171
  static let fpCompleted = 2211
  static let parameterMustBePostfix = 2136
  static let couldNotDetermineSubscript = 2139
  static let subscriptContainNoStateVar = 2140
  static let wrongTupleFieldName = 2141
  static let wrongRecordFieldName = 2142
  static let unchangedVariableChanged = 2143
  static let exceptAppliedToUnknownField = 2144
  static let symmetrySetTooSmall = 2300
  static let specificationFeaturesTemporalQuantifier = 2301
  static let moduleTlcgetUndefined = 2145
  static let moduleOverflow = 2178
  static let moduleOneArgumentError = 2283
  static let moduleArgumentError = 2169
  static let moduleArgumentErrorAn = 2266
  static let moduleArgumentNotInDomain = 2183
  static let moduleDivisionByZero = 2179
  static let moduleNullPowerNull = 2180
  static let moduleApplyingToWrongValue = 2176
  static let moduleCompareValue = 2155
  static let moduleApplyEmptySeq = 2184
  static let moduleCheckMemberOf = 2158
  static let moduleBagUnion1 = 2177
  static let moduleTransitiveClosure = 2157
  static let moduleComputingCardinality = 2181
  static let moduleEvaluating = 2182
  static let moduleValueJavaMethodOverride = 2154
  static let moduleValueJavaMethodOverrideLoaded = 2168
  static let moduleValueJavaMethodOverrideMismatch = 2400
  static let moduleValueJavaMethodOverrideIdentifierMismatch = 2403
  static let moduleValueJavaMethodOverrideModuleMismatch = 2402
  static let moduleOverrideStdout = 20000
  static let featureUnsupported = 2156
  static let featureUnsupportedLivenessSymmetry = 2279
  static let featureLivenessConstraints = 2284
  static let liveBegraphFailedToConstruct = 2159
  static let liveImplied = 2212
  static let liveImpliedDebug = 2263
  static let liveWrongFormulaFormat = 2214
  static let liveEncounteredActions = 2249
  static let liveStatePredicateNonBool = 2250
  static let liveCannotEvalFormula = 2251
  static let liveEncounteredNonboolPredicate = 2252
  static let liveFormulaTautology = 2253
  static let liveFormulaAndFairnessTautology = 2258
  static let liveFormulaStateLevel = 2255
  static let configNoSpecButProperty = 2257
  static let configNoFairnessButLiveProperty = 2259
  static let expectedValue = 2215
  static let expectedExpression = 2246
  static let expectedExpressionInComputing = 2247
  static let expectedExpressionInComputing2 = 2248
  static let chooseArgumentsWrong = 2164
  static let chooseUpperBound = 2165
  static let fpValueAlreadyOnDisk = 2166
  static let argumentMismatch = 2170
  static let tooMnyPossibleStates = 2172
  static let errorReplacingModules = 2173
  static let computingInit = 2189
  static let computingInitProgress = 2269
  static let initGenerated4 = 2208
  static let searchDepth = 2194
  static let stateGraphOutdegree = 2268
  static let checkpointStart = 2195
  static let checkpointRecoverStart = 2197
  static let checkpointRecoverEnd = 2198
  static let checkpointRecoverEndDfid = 2203
  static let checkpointRecoverSettingsMismatch = 2285
  static let checkpointRecoverSettingsUnverifiable = 2286
  static let checkpointRecoverRevisionMismatch = 2287
  static let stats = 2199
  static let statsDfid = 2204
  static let statsSimu = 2210
  static let progressStartStatsDfid = 2205
  static let coverageValue = 2221
  static let coverageValueCost = 2775
  static let coverageVar = 2779
  static let coverageInit = 2773
  static let coverageNext = 2772
  static let coverageConstraint = 2778
  static let coverageProperty = 2774
  static let coverageMismatch = 2776
  static let coverageEnd = 2202
  static let coverageEndOverhead = 2777
  static let configValueNotAssignedToConstantParam = 2222
  static let configRhsIdAppearedAfterLhsId = 2223
  static let configWrongSubstitution = 2224
  static let configUndefinedOrNoOperator = 2280
  static let configSubstitutionNonConstant = 2281
  static let configWrongSubstitutionNumberOfArgs = 2225
  static let configIdDoesNotAppearInSpec = 2226
  static let configNotBothSpecAndInit = 2227
  static let configSpecifiedNotDefined = 2229
  static let configIdHasValue = 2230
  static let configTheoremNotCheckable = 2288
  static let configMissingInit = 2231
  static let configMissingNext = 2232
  static let configIdMustNotBeConstant = 2233
  static let configOpNoArgs = 2234
  static let configOpNotInSpec = 2235
  static let configOpIsEqual = 2236
  static let configSpecIsTrivial = 2237
  static let cantHandleSubscript = 2238
  static let cantHandleConjunct = 2239
  static let cantHandleTooManyNextStateRels = 2240
  static let traceTooLong = 2282
  static let configPropertyActionLevelSquareASubV = 2273
  static let configPropertyActionLevelAngleASubV = 2274
  static let configPropertyNotCorrectlyDefined = 2241
  static let configOpArityInconsistent = 2242
  static let configNoStateType = 2243
  static let cantHandleRealNumbers = 2244
  static let integerTooBig = 2265
  static let noModules = 2245
  static let enabledWrongFormula = 2260
  static let encounteredFormulaInPredicate = 2261
  static let environmentJvmGc = 2401
  static let statePrint1 = 2216
  static let teSpecGenerationComplete = 2501
  static let cfgLexicalError = 5007
  static let cfgErrorReadingFile = 5001
  static let general = 1000
  static let stateNotCompletelySpecifiedNext = 2109
  static let invariantViolatedLevel = 2146
  static let invariantEvaluationFailed = 2111
  static let actionPropertyEvaluationFailed = 2113
  static let temporalPropertyViolated = 2116
  static let backToState = 2122
  static let checkParamUnrecognized = 3113
  static let wrongCommandlineParamsTLC = 1102
  static let valueAssertFailed = 2132
  static let liveCannotHandleFormula = 2213
  static let starting = 2185
  static let finished = 2186
  static let modeModelChecking = 2187
  static let modeDepthFirst = 2271
  static let modeSimulation = 2188
  static let initGenerated1 = 2190
  static let initGenerated2 = 2191
  static let checkingTemporalProperties = 2192
  static let checkingTemporalPropertiesEnd = 2267
  static let success = 2193
  static let progressStats = 2200
  static let progressStatsDepthFirst = 2206
  static let progressSimulation = 2209
  static let coverageStart = 2201
  static let configIdRequiresNoArg = 2228
  static let configPropertyActionLevel = 2272
  static let statePrint2 = 2217
  static let statePrint3 = 2218
  static let cfgMissingId = 5003
  static let cfgTwiceKeyword = 5004
  static let cfgExpectId = 5005
  static let cfgGeneral = 5002
  static let cfgExpectedSymbol = 5006
  static let possibleUnwitnessed = 2780
  static let teSpecGenerationError = 2502
}

enum MessageCatalog {
  static let templates: [Int: String] = [
    Code.wrongCommandlineParamsTLC: "%1%\nUsage: java tlc2.TLC [-help] [-option] inputfile",
    Code.systemOutOfMemory: """
      Java ran out of memory.  Running Java with a larger memory allocation
      pool (heap) may fix this.  But it won't help if some state has an enormous
      number of successor states, or if TLC must compute the value of a huge set.
      """,
    Code.systemOutOfMemoryTooManyInit: "Out Of Memory. There are probably too many initial states.",
    Code.systemOutOfMemoryLiveness: """
      Java ran out of memory during liveness checking.  Running Java with a larger memory
      allocation pool (heap) may fix this.  But it won't help if paths in the liveness \
      graph
      have an enormous number of states.
      """,
    Code.systemStackOverflow: """
      This was a Java StackOverflowError. It was probably the result
      of an incorrect recursive function definition that caused TLC to enter
      an infinite loop when trying to compute the function or its application
      to an element in its putative domain.
      """,
    Code.ppParsingValue: "error while parsing %1%\n%2%",
    Code.ppFormatingValue: "error while formating %1%\n%2%",
    Code.metadirExists: """
      TLC writes its files to a directory which name is generated from the current time.
      This directory should be %1%, but that directory already exists.
      Trying to run TLC again will probably fix this problem.

      """,
    Code.metadirCanNotBeCreated: "TLC could not make a directory for the disk files it needs to write.\n",
    Code.initialState: "%1%\nWhile working on the initial state:\n%2%",
    Code.nestedExpression: """
      The error occurred when TLC was evaluating the nested
      expressions at the following positions:
      %1%
      """,
    Code.assumptionFalse: "Assumption %1% is false.",
    Code.assumptionEvaluationError: "Evaluating assumption %1% failed.\n%2%",
    Code.stateNotCompletelySpecifiedInitial: "State is not completely specified by the initial predicate:\n%1%",
    Code.invariantViolatedInitial: "Invariant %1% is violated by the initial state:\n%2%",
    Code.propertyViolatedInitial: "Property %1% is violated by the initial state:\n%2%",
    Code.invariantViolatedBehavior: "Invariant %1% is violated.",
    Code.actionPropertyViolatedBehavior: "Action property %1% is violated.",
    Code.deadlockReached: "Deadlock reached.",
    Code.statesAndNoNextAction: "No next state actions defined to generate successor states from.",
    Code.failedToRecoverNext: "Failed to recover the next state from its fingerprint.",
    Code.noStatesSatisfyingInit: "There is no state satisfying the initial state predicate.",
    Code.stringModuleNotFound: "This is a TLC bug: TLC could not find its built-in String module.\n",
    Code.errorState: "The error state is:\n",
    Code.behaviorUpToThisPoint: "The behavior up to this point is:",
    Code.failedToRecoverInit: "Failed to recover the initial state from its fingerprint.",
    Code.bug: "This is probably a TLC bug(%1%).",
    Code.valueAssertFailed: "The first argument of Assert evaluated to FALSE; the second argument was:\n%1%",
    Code.parameterMustBePostfix: "Parameter must be a postfix operator",
    Code.couldNotDetermineSubscript: """
      TLC could not determine if the subscript of the next-state relation contains
      all state variables. Proceed with fingers crossed.
      """,
    Code.subscriptContainNoStateVar: """
      The subscript of the next-state relation specified by the specification
      does not seem to contain the state variable %1%
      """,
    Code.wrongTupleFieldName: "Tuple field name %1% is not an integer.",
    Code.wrongRecordFieldName: "Record field name %1% is not a string.",
    Code.unchangedVariableChanged: "The variable %1% was changed while it is specified as UNCHANGED at\n%2%",
    Code.exceptAppliedToUnknownField: "The EXCEPT was applied to non-existing fields of the value at\n%1%",
    Code.moduleTlcgetUndefined: "TLCGet(%1%) was undefined.",
    Code.fingerprintException: "TLC was unable to fingerprint.\n\nFingerprint Stack Trace:\n%1%\nReason:\n%2%",
    Code.stateNotCompletelySpecifiedLive: """
      The action formula A appearing in a WF_v(A) or SF_v(A) operator does not specify the \
      primed value of the variable %1% occurring in the state formula v.

      """,
    Code.invariantConstantLevel: """
      The invariant %1% is a constant-level formula (i.e., it contains no variables, \
      primes, or temporal operators) and evaluates to %2%. To assert constant-level \
      formulas in your spec, use ASSUME ConstInv. If you optionally want to give the \
      assumption a name, write ASSUME YourAssumption == ConstInv instead. See \
      https://explain.tlapl.us/assumptions-and-invariants for additional details.
      """,
    Code.moduleValueJavaMethodOverride: """
      Attempted to apply the operator overridden by the Java method
      %1%,
      but it produced the following error:
      %2%
      """,
    Code.moduleCompareValue: "Attempted to compare %1% with the value\n%2%",
    Code.featureUnsupported: "%1%",
    Code.moduleTransitiveClosure: """
      Attempted to apply TransitiveClosure to a set containing
      the following value:
      %1%
      """,
    Code.moduleCheckMemberOf: "Attempted to check if the value:\n%1%\nis an element of %2%.",
    Code.liveBegraphFailedToConstruct: "BEGraph.GetPath: Failed to construct a path.",
    Code.chooseArgumentsWrong: "The arguments to %1% are not appropriate.",
    Code.chooseUpperBound: "Choose can only deal with numbers up to %1%",
    Code.fpValueAlreadyOnDisk: "DiskFPSet.mergeNewEntries: %1% is already on disk.\n",
    Code.moduleValueJavaMethodOverrideLoaded: "Loading %1% operator override from %2% with signature: %3%.",
    Code.moduleArgumentError: "The %1% argument of %2% should be a %3%, but instead it is:\n%4%",
    Code.argumentMismatch: "Argument mismatch in operator application.\n%1%",
    Code.parsingFailed2: "Parsing or semantic analysis failed.%1%",
    Code.tooMnyPossibleStates: "Too many possible next states for the last state in the trace.",
    Code.errorReplacingModules: """
      Found a Java class for module %1%, but unable to read
      it as a Java class object. %2%
      """,
    Code.moduleApplyingToWrongValue: "Applying %1% to the following value,\nwhich is not %2%:\n%3%",
    Code.moduleBagUnion1: """
      Attempted to apply BagUnion to the following set, whose
      element is not a bag:
      %1%
      """,
    Code.moduleOverflow: "Overflow when computing %1%",
    Code.moduleDivisionByZero: "The second argument of \\div is 0.",
    Code.moduleNullPowerNull: "0^0 is undefined.",
    Code.moduleComputingCardinality: "Attempted to compute cardinality of the value\n%1%",
    Code.moduleEvaluating: "Evaluating an expression of the form %1% when s is not a %2%:\n%3%",
    Code.moduleArgumentNotInDomain: """
      The %1% argument of %2% must be in the domain of its %3% argument:
      %4%
      , but instead it is
      %5%
      """,
    Code.moduleApplyEmptySeq: "Attempted to apply %1% to the empty sequence.",
    Code.computingInit: "Computing initial states...",
    Code.searchDepth: "The depth of the complete state graph search is %1%.",
    Code.checkpointStart: "Checkpointing of run %1%",
    Code.checkpointRecoverStart: "Starting recovery from checkpoint %1%",
    Code.checkpointRecoverEnd: "Recovery completed. %1% states examined. %2% states on queue.",
    Code.stats: "%1% states generated, %2% distinct states found, %3% states left on queue.",
    Code.coverageEnd: "End of statistics.",
    Code.checkpointRecoverEndDfid: "Recovery completed. %1% states examined.",
    Code.statsDfid: "%1% states generated, %2% distinct states found.",
    Code.progressStartStatsDfid: "Starting level %1%: %2% states generated, %3% distinct states found.",
    Code.initGenerated4: """
      Finished computing initial states: %1% states generated, with %2% of them distinct.
      """,
    Code.statsSimu: "The number of states generated: %1%\nSimulation using seed %2% and aril %3%",
    Code.fpCompleted: "%1%, work completed. Thank you!",
    Code.liveImplied: "Implied-temporal checking--satisfiability problem has %1% branches.",
    Code.liveWrongFormulaFormat: "Temporal formulas containing actions must be of forms <>[]A or []<>A.",
    Code.expectedValue: "TLC expected a %1% value, but did not find one. %2%",
    Code.statePrint1: "%1%:\n%2%",
    Code.sanyEnd: "SANY finished.",
    Code.sanyStart: "Starting SANY...",
    Code.coverageValue: "  %1%: %2%",
    Code.configValueNotAssignedToConstantParam: "The constant parameter %1% is not assigned a value by the configuration file.",
    Code.configRhsIdAppearedAfterLhsId: """
      In the configuration file, the identifier %1% appears
      on the right-hand side of a <- after already appearing on the
      left-hand side of one.
      """,
    Code.configWrongSubstitution: "The configuration file substitutes for %1% with the undefined identifier %2%.",
    Code.configWrongSubstitutionNumberOfArgs: """
      The configuration file substitutes for %1% with %2% of different number of arguments.
      """,
    Code.configIdDoesNotAppearInSpec: """
      In the configuration file, the identifier %1% does not appear in the specification.
      """,
    Code.configNotBothSpecAndInit: "The configuration file cannot specify both INIT/NEXT and SPECIFICATION fields.",
    Code.configSpecifiedNotDefined: """
      The %1% %2% specified in the configuration file
      is not defined in the specification.
      """,
    Code.configIdHasValue: "The %1% of %2% is equal to %3%",
    Code.configMissingInit: "The configuration file did not specify the initial state predicate.",
    Code.configMissingNext: "The configuration file did not specify the next state predicate.",
    Code.configIdMustNotBeConstant: "The %1% %2% cannot be a constant.",
    Code.configOpNoArgs: "The operator %1% cannot take any argument.",
    Code.configOpNotInSpec: "The operator %1% is not defined in the spec.",
    Code.configOpIsEqual: "The operator %1%, which equals %2%,\ncannot be used as a %3%",
    Code.configSpecIsTrivial: "The spec is trivially false because %1% is false.",
    Code.cantHandleSubscript: "TLC cannot handle subscript %1%",
    Code.cantHandleConjunct: "TLC cannot handle this conjunct of the spec:\n%1%",
    Code.cantHandleTooManyNextStateRels: """
      The specification contains more than one conjunct of the form [][Next]_v,
      but TLC can handle only specifications with one next-state relation.
      """,
    Code.configPropertyNotCorrectlyDefined: "The property %1% is not correctly defined.",
    Code.configOpArityInconsistent: "The arity of the operator %1% is inconsistent in the configuration file.",
    Code.configNoStateType: "The configuration file did not specify types for state variables.",
    Code.cantHandleRealNumbers: "TLC can't handle real numbers.\n%1%",
    Code.noModules: """
      In the configuration file, the module name %1% is not a module in the specification.
      """,
    Code.expectedExpression: "TLC expected a %1% expression, but did not find one.\n%2%",
    Code.expectedExpressionInComputing: "In computing %1%, TLC expected a %2% expression,\nbut instead found %3%.\n%4%",
    Code.expectedExpressionInComputing2: "In computing %1%, TLC expected a %2% expression,\nbut didn't find one.\n%3%",
    Code.liveEncounteredActions: "TLC encountered actions when computing closure.",
    Code.liveStatePredicateNonBool: "A state predicate was evaluated to a non-boolean value.",
    Code.liveCannotEvalFormula: "Can not evaluate a temporal formula %1%F.",
    Code.liveEncounteredNonboolPredicate: "Encountered an action predicate that's not a boolean.",
    Code.liveFormulaTautology: "Temporal formula is a tautology (its negation is unsatisfiable).",
    Code.liveFormulaStateLevel: """
      The formula %1% is a state-level formula, but it was used as a PROPERTY (or \
      PROPERTIES), where a temporal formula is typically expected. State-level formulas \
      used as PROPERTY or PROPERTIES are only checked in the initial state. To verify that \
      the formula %1% holds in all states of every behavior, use INVARIANT %1% instead. \
      Alternatively, applying the \"always\" temporal operator ([]) to the state-level \
      formula %1% changes it into a temporal formula, asserting that %1% holds in all \
      states of every behavior. See https://explain.tlapl.us/invariants-and-properties for \
      additional details.
      """,
    Code.noStatesSatisfyingInitAndConstraint: """
      There is no state satisfying the initial state predicate and the state-constraint(s).
      """,
    Code.configNoSpecButProperty: """
      The stuttering counterexample above may be caused by the absence of a behavior \
      specification (SPECIFICATION). Only INIT and NEXT have been provided, so TLC permits \
      infinite stuttering. To rule out such counterexamples, use SPECIFICATION Spec, with \
      Spec asserting a suitable fairness constraint (compare Chapter 8, page 87ff of \
      Specifying Systems at https://lamport.azurewebsites.net/tla/book.html).
      """,
    Code.liveFormulaAndFairnessTautology: """
      Implied-temporal checking is a tautology.
      The temporal formula %1% at %2% equals
      the fairness constraints of the behavior specification %3% at %4%.
      Therefore, checking whether %3% => %1% using TLC will never result in a violation of \
      %1%.
      """,
    Code.configNoFairnessButLiveProperty: """
      The stuttering counterexample above may be caused by the absence of a fairness \
      constraint in the behavior specification %1% defined at %2%. To rule out such \
      counterexamples, conjoin a suitable fairness constraint to %1% (compare Chapter 8, \
      page 87ff of Specifying Systems at https://lamport.azurewebsites.net/tla/book.html).
      """,
    Code.enabledWrongFormula: "In computing ENABLED, TLC encountered a temporal formula (%1%).\n%2%",
    Code.encounteredFormulaInPredicate: """
      TLC encountered a temporal formula (%1%) when evaluating a predicate or action.
      %2%
      """,
    Code.version: "TLC2 %1%",
    Code.liveImpliedDebug: """
      Implied-temporal checking--branch of satisfiable problem has %1% possible error \
      model(s), %2% promise(s), %3% state check(s), %4% action check(s), and a tableau with \
      %5% node(s).
      """,
    Code.counterExample: "The following behavior constitutes a counter-example:\n",
    Code.integerTooBig: "TLC can't handle a number this big.\n%1%",
    Code.moduleArgumentErrorAn: "The %1% argument of %2% should be an %3%, but instead it is:\n%4%",
    Code.stateGraphOutdegree: """
      The average outdegree of the complete state graph is %2% (minimum is %1%, the maximum \
      %4% and the 95th percentile is %3%).
      """,
    Code.computingInitProgress: "Computed %1% initial states...",
    Code.configPropertyActionLevel: """
      The formula %1% at %2% is an action-level formula (i.e., it contains no temporal \
      operators). Only temporal-level (or state-level) formulas are allowed under PROPERTY \
      or PROPERTIES. To check that action %1% holds in *every* step of the behavior, define \
      a temporal property: Let A be the formula at %2%; rewrite A as [][A]_v, where v is a \
      state function (typically the tuple of variables) (compare page 90 of Specifying \
      Systems at https://lamport.azurewebsites.net/tla/book.html).
      """,
    Code.configPropertyActionLevelSquareASubV: """
      The formula %1% at %2% is an action-level formula (i.e., it contains no temporal \
      operators). Only temporal-level (or state-level) formulas are allowed under PROPERTY \
      or PROPERTIES. To check that action %1% holds in *every* step of the behavior, define \
      a temporal property by applying the \"always\" temporal operator ([]) to the formula \
      at %2% (compare page 90 of Specifying Systems at \
      https://lamport.azurewebsites.net/tla/book.html).
      """,
    Code.configPropertyActionLevelAngleASubV: """
      The formula %1% at %2% is an action-level formula (i.e., it contains no temporal \
      operators). Only temporal-level (or state-level) formulas are allowed under PROPERTY \
      or PROPERTIES. To check that infinitely many %1% steps occur, define a temporal \
      property by applying the \"always eventually\" temporal operator combination ([]<>) \
      to the formula at %2% (compare page 91 of Specifying Systems at \
      https://lamport.azurewebsites.net/tla/book.html).
      """,
    Code.featureUnsupportedLivenessSymmetry: """
      Declaring symmetry during liveness checking is dangerous. It might cause TLC to miss \
      violations of the stated liveness properties. Please check liveness without symmetry \
      defined.
      """,
    Code.configUndefinedOrNoOperator: "In evaluation, the identifier %1% is either undefined or not an operator.\n%2%",
    Code.configSubstitutionNonConstant: "The configuration file substitutes constant %1% with non-constant %2%%3%",
    Code.traceTooLong: """
      The specification contains one or more behaviors with 65536 or more states,
      but TLC can only handle behaviors of length up to 65535 states. The last
      state in the behavior is:
      %1%
      """,
    Code.moduleOneArgumentError: "The argument of %1% should be a %2%, but instead it is:\n%3%",
    Code.featureLivenessConstraints: """
      Declaring state or action constraints during liveness checking is dangerous: Please \
      read section 14.3.5 on page 247 of Specifying Systems \
      (https://lamport.azurewebsites.net/tla/book.html) and optionally the discussion at \
      https://discuss.tlapl.us/msg00994.html for more details.
      """,
    Code.checkpointRecoverSettingsMismatch: """
      Recovering this checkpoint with different settings can produce inconsistent state \
      counts and counterexamples with missing or incorrect states. Results may be \
      unreliable.
      The checkpoint was created with -seed %1% -fp %2% -workers %3% (fingerprint %4%).
      This run is using -seed %5% -fp %6% -workers %7% (fingerprint %8%).
      Changed: %9%.
      To match the checkpoint, rerun with -seed %1% -fp %2% -workers %3%.
      Recovery will continue with the current settings at your own risk.
      """,
    Code.checkpointRecoverSettingsUnverifiable: """
      Checkpoint settings metadata could not be verified (%1%). Results may be unreliable. \
      States may be skipped and counterexamples may contain missing or incorrect states.
      The metadata is truncated or malformed, so TLC cannot confirm that -seed, -fp, and \
      -workers match the checkpoint.
      Recovery will continue with the current settings at your own risk.
      """,
    Code.checkpointRecoverRevisionMismatch: """
      This checkpoint was created by TLC revision %1%, but this run is TLC revision %2%. \
      Recovering a checkpoint with a different TLC version is not supported: states may be \
      skipped and counterexamples may contain missing or incorrect states.
      Recovery will continue with this TLC version at your own risk.
      """,
    Code.configTheoremNotCheckable: """
      The %1% %2% is a theorem that TLC cannot check.
      TLC checks a theorem only as a property of the form Spec => P, where Spec is the \
      SPECIFICATION.
      For any other theorem, TLC would check only that it holds of the behaviors of Spec, \
      not that it is valid.
      """,
    Code.symmetrySetTooSmall: """
      The set%1% %2% %3% been defined to be a symmetry set but contain%4% less than two \
      elements.
      """,
    Code.specificationFeaturesTemporalQuantifier: """
      TLC does not support temporal existential, nor universal, quantification over state \
      variables.
      """,
    Code.moduleValueJavaMethodOverrideMismatch: "Failed to match %1% operator override from %2% with signature: %3%.",
    Code.environmentJvmGc: """
      Please run the Java VM, which executes TLC with a throughput optimized garbage \
      collector, by passing the \"-XX:+UseParallelGC\" property.
      """,
    Code.moduleValueJavaMethodOverrideModuleMismatch: """
      Failed to match %1% operator override from %2% with signature: %3% (no such module).
      """,
    Code.moduleValueJavaMethodOverrideIdentifierMismatch: """
      Failed to match %1% operator override from %2% with signature: %3% (no such operator).
      """,
    Code.postconditionFalse: "Postcondition %1% at %2% is false.",
    Code.postconditionEvaluationError: "Evaluating postcondition %1% at %2% failed.\n%3%",
    Code.teSpecGenerationComplete: "Trace exploration spec path: %1%",
    Code.teSpecGenerationError: "Failed to generate trace exploration spec; error message: %1%",
    Code.coverageNext: "%1%: %2%:%3%",
    Code.coverageInit: "%1%: %2%:%3%",
    Code.coverageProperty: "%1%",
    Code.coverageValueCost: "  %1%: %2%:%3%",
    Code.coverageMismatch: """
      CostModel lookup failed for expression <%1%>. Reporting costs into <%2%> instead \
      (Safety and Liveness checking is unaffected. Please report a bug.)
      """,
    Code.coverageEndOverhead: """
      End of statistics (please note that for performance reasons large models
      are best checked with coverage and cost statistics disabled).
      """,
    Code.coverageConstraint: "%1%: %2%:%3%",
    Code.coverageVar: "<%1% %2%>: %3%",
    Code.possibleUnwitnessed: """
      The _POSSIBLE predicate %1% at %2% was never witnessed.
      Others may be unwitnessed too; only witnessed predicates appear with a
      non-zero count in the record printed above.
      See https://explain.tlapl.us/possible-conditions for additional details.
      """,
    Code.parsingFailed: "Parsing or semantic analysis failed.",
    Code.checkParamExpectConfigFilename: "Expect a file name for -config option.",
    Code.checkParamUsage: "Usage: java tlc2.tool.CheckImplFile [-option] inputfile",
    Code.checkParamMissingTlaModule: "Missing input TLA+ module.",
    Code.checkParamNeedToSpecifyConfigDir: "need to specify the metadata directory for recovery.",
    Code.checkParamWorkerNumberRequired: "Worker number required. But encountered %1%",
    Code.checkParamWorkerNumberTooSmall: "At least one worker is required.",
    Code.checkParamWorkerNumberRequired2: "Expect an integer for -workers option.",
    Code.checkParamDepthRequired: "Depth must be an integer. But encountered %1%",
    Code.checkParamDepthRequired2: "Expect an integer for -depth option.",
    Code.checkParamTraceRequired: "Expect a filename for -trace option.",
    Code.checkParamCovreageRequired: "An integer for coverage report interval required. But encountered %1%",
    Code.checkParamCovreageRequired2: "Coverage report interval required.",
    Code.checkParamCovreageTooSmall: "Expect a nonnegative integer for -coverage option.",
    Code.checkParamTooManyInputFiles: "More than one input files: %1% and %2%",
    Code.cfgErrorReadingFile: """
      TLC encountered the following error when trying to read the configuration file %1%:
      %2%
      """,
    Code.cfgGeneral: "TLC found an error in the configuration file at line %1%\n",
    Code.cfgMissingId: """
      TLC found an error in the configuration file at line %1%
      The keyword %2% was not followed by an identifier.
      """,
    Code.cfgTwiceKeyword: """
      TLC found an error in the configuration file at line %1%
      The keyword %2% appeared twice.
      """,
    Code.cfgExpectId: """
      TLC found an error in the configuration file at line %1%
      Expected an identifier after %2%.
      """,
    Code.cfgExpectedSymbol: """
      TLC found an error in the configuration file at line %1%
      It was expecting %2%, but did not find it.
      """,
    Code.cfgLexicalError: "TLC found an error in the configuration file:\n%1%",
    Code.moduleOverrideStdout: "%1%",
  ]
}
