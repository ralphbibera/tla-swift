/// tla-ts src/prover/first-order.ts

private let characterNames: [UInt32: String] = [
  0x21: "excl_",  // !
  0x23: "hash_",  // #
  0x24: "doll_",  // $
  0x25: "perc_",  // %
  0x26: "ampe_",  // &
  0x27: "quot_",  // '
  0x28: "lpar_",  // (
  0x29: "rpar_",  // )
  0x2a: "star_",  // *
  0x2b: "plus_",  // +
  0x2d: "dash_",  // -
  0x2e: "peri_",  // .
  0x2f: "slas_",  // /
  0x3a: "colo_",  // :
  0x3c: "less_",  // <
  0x3d: "equa_",  // =
  0x3e: "more_",  // >
  0x3f: "ques_",  // ?
  0x40: "atsi_",  // @
  0x5b: "lbrk_",  // [
  0x5c: "bksl_",  // \
  0x5d: "rbrk_",  // ]
  0x5e: "care_",  // ^
  0x5f: "unde_",  // _
  0x7c: "vert_",  // |
  0x7e: "tild_",  // ~
]

private let forbiddenIdentifiers: Set<String> = Set(
  [
    "All Append Bijections Case CaseArm CaseOther Char Choice EnumFuncSet Ex Fcn FuncSet INTER Id",
    "Image Injections Injective InjectiveOn Int Inverse Len Let Monotonic Nat Nibble Not PeanoAxioms",
    "Pred Product Range Seq String Succ Surjections Surjective TYPE Trueprop Zero abs addElt addnat",
    "all antisymmetric any aprop arbitrary args arith_add asms bAll bChoice bEx boolify c cap cargs",
    "case_arm case_arms cases_conj cases_equal cases_forall cases_implies char cidts classes cond",
    "conj conjunction converse cs cup default diff diffnat disj div divmodNat divmod_rel domrng",
    "domrngs dummy dummy_pattern dvd emptySeq eq equivalence except extend fapply float_const",
    "float_token fun geq gfp greater id idt idts iff imp in index infinity irreflexive isAFcn isASeq",
    "isBool isNeg isPos itself leq less letbind letbinds lfp logic longid minus mod mult multnat",
    "natInterval num num_const oneArg prod prop psubset psupset pttrn pttrns reflexive rel_comp",
    "rel_domain rel_image rel_range setOfAll setOfPairs setminus sgn sort sort_constraint struct",
    "subsetOf subseteq symmetric term tid tpl transitive tvar type types upair upto var xcpt xnum",
    "xstr",
    "ML ML_command ML_export ML_file ML_file_debug ML_file_no_debug ML_prf ML_val ROOTS_file",
    "SML_export SML_file SML_file_debug SML_file_no_debug SML_import abbreviation abbrevs alias also",
    "and apply apply_end assume assumes attribute_setup axiomatization back begin bibtex_file binder",
    "bundle by case chapter class class_deps code_datatype compile_generated_files consider",
    "constrains consts context corollary declaration declare default_sort defer define defines",
    "definition done end experiment export_files export_generated_files export_prefix external_file",
    "external_files extract extract_type finally find_consts find_theorems fix fixes for from",
    "full_prf generate_file global_interpretation guess have help hence hide_class hide_const",
    "hide_fact hide_type if imports in include includes including infix infixl infixr instance",
    "instantiation interpret interpretation is judgment keywords lemma lemmas let local_setup locale",
    "locale_deps method_setup moreover named_theorems next no_notation no_syntax no_translations",
    "no_type_notation nonterminal notation note notepad notes obtain obtains oops open opening oracle",
    "output overloaded overloading paragraph parse_ast_translation parse_translation pervasive prefer",
    "premises presume prf print_ML_antiquotations print_abbrevs print_antiquotations",
    "print_ast_translation print_attributes print_bundles print_cases print_classes print_codesetup",
    "print_commands print_context print_definitions print_defn_rules print_facts print_interps",
    "print_locale print_locales print_methods print_options print_rules print_simpset print_state",
    "print_statement print_syntax print_term_bindings print_theorems print_theory print_trans_rules",
    "print_translation private proof prop proposition qed qualified realizability realizers rewrites",
    "schematic_goal section setup show shows simproc_setup sorry structure subclass subgoal sublocale",
    "subparagraph subsection subsubsection supply syntax syntax_declaration term text text_raw then",
    "theorem theory thm thm_deps thm_oracles thus thy_deps translations txt typ type_alias",
    "type_notation type_synonym typed_print_translation typedecl ultimately unbundle unchecked",
    "unfolding unused_thms using welcome when where with write",
    "O max status",
  ]
  .joined(separator: " ")
  .split(separator: " ")
  .map(String.init)
)

private func isAsciiLetter(_ scalar: UnicodeScalar) -> Bool {
  (scalar.value >= 0x41 && scalar.value <= 0x5a) || (scalar.value >= 0x61 && scalar.value <= 0x7a)
}

private func isAsciiAlnum(_ scalar: UnicodeScalar) -> Bool {
  isAsciiLetter(scalar) || (scalar.value >= 0x30 && scalar.value <= 0x39)
}

private func getCharacterName(_ scalar: UnicodeScalar) throws -> String? {
  if isAsciiAlnum(scalar) { return nil }
  guard let name = characterNames[scalar.value] else { throw TlapmBugError() }
  return name
}

func pickle(_ name: String) throws -> String {
  let scalars = Array(name.unicodeScalars)
  let hasOuterLetters =
    scalars.first.map(isAsciiLetter) == true && scalars.last.map(isAsciiLetter) == true
  var isPlain = hasOuterLetters
  if isPlain {
    for scalar in scalars {
      if (try getCharacterName(scalar)) != nil {
        isPlain = false
        break
      }
    }
  }
  if isPlain && !forbiddenIdentifiers.contains(name) { return name }
  var out = "a_"
  for scalar in scalars {
    if let mapped = try getCharacterName(scalar) {
      out += mapped
    } else {
      out.unicodeScalars.append(scalar)
    }
  }
  return out + "a"
}

private let temporalOperators: [ProofBuiltin: (symbol: String, arity: Int)] = [
  .leadsto: ("Leadsto", 2),
  .enabled: ("ENABLED", 1),
  .cdot: ("\\cdot", 2),
  .actplus: ("-+->", 2),
  .boxTrue: ("[]", 1),
  .boxFalse: ("[]", 1),
  .diamond: ("<>", 1),
]

func getUnprintableError(_ builtin: ProofBuiltin, _ arity: Int, _ whereText: String) -> TlaError {
  let isFrontend = builtin == .prime || builtin == .strongPrime || builtin == .unchanged
  if isFrontend && arity == 1 { return TlapmBugError() }
  if let temporal = temporalOperators[builtin], temporal.arity == arity {
    return TlaProverError("Unsupported operator `\(temporal.symbol)`.\n")
  }
  return TlaProverError(whereText)
}

func splitFirstBound(_ quantifier: ProofQuantifier, _ bounds: [ProofBound], _ body: Expr) throws
  -> (first: ProofBound, inner: Expr)
{
  guard let first = bounds.first else { throw TlapmBugError() }
  var undittoed = Array(bounds.dropFirst())
  if !undittoed.isEmpty, case .ditto = undittoed[0].domain {
    undittoed[0].domain = first.domain
  }
  if undittoed.isEmpty { return (first: first, inner: body) }
  let shiftedBounds = try undittoed.map { other -> ProofBound in
    guard case .domain(let expression) = other.domain else { return other }
    var updated = other
    updated.domain = .domain(try shiftExpr(1, expression))
    return updated
  }
  return (
    first: first,
    inner: Expr(
      .quant(quantifier, bounds: shiftedBounds, body: body), ExprProps(location: body.location))
  )
}

func printFact<Printed>(_ context: ObligationContext, _ print: () throws -> Printed) throws
  -> Result<Printed, TlaUnsupportedError>
{
  let depth = context.stack.count
  do {
    return .success(try print())
  } catch let error as TlaUnsupportedError {
    popNames(context, context.stack.count - depth)
    return .failure(error)
  }
}

private let maxSuccessors = 1_000_000

func getSuccessorCount(_ integer: String) throws -> Int {
  let units = Array(integer.utf8)
  var index = 0
  while index < units.count && (units[index] == 0x20 || (0x09...0x0d).contains(units[index])) {
    index += 1
  }
  var isNegative = false
  if index < units.count {
    if units[index] == 0x2d {
      isNegative = true
      index += 1
    } else if units[index] == 0x2b {
      index += 1
    }
  }
  var value = 0
  var hasDigits = false
  while index < units.count && units[index] >= 0x30 && units[index] <= 0x39 {
    hasDigits = true
    let digit = Int(units[index] - 0x30)
    if !isNegative && value > (maxSuccessors - digit) / 10 {
      // Deviation from tlapm: its chain of successors for a numeral past a million runs out of memory.
      throw TlaUnsupportedError("the numeral \(integer)")
    }
    if value <= maxSuccessors {
      value = value * 10 + digit
    }
    index += 1
  }
  if !hasDigits { return 0 }
  return isNegative ? -value : value
}
