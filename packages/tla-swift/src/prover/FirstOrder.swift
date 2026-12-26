import Foundation

private let characterNames: [String: String] = [
  "!": "excl_", "#": "hash_", "$": "doll_", "%": "perc_", "&": "ampe_", "'": "quot_",
  "(": "lpar_", ")": "rpar_", "*": "star_", "+": "plus_", "-": "dash_", ".": "peri_",
  "/": "slas_", ":": "colo_", "<": "less_", "=": "equa_", ">": "more_", "?": "ques_",
  "@": "atsi_", "[": "lbrk_", "\\": "bksl_", "]": "rbrk_", "^": "care_", "_": "unde_",
  "|": "vert_", "~": "tild_",
]

private let forbidden: Set<String> = Set(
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

private func isLetter(_ character: Character) -> Bool {
  character >= "A" && character <= "Z" || character >= "a" && character <= "z"
}

private func isLetterOrDigit(_ character: Character) -> Bool {
  isLetter(character) || character >= "0" && character <= "9"
}

private func getCharacterName(_ character: Character) throws -> String? {
  if isLetterOrDigit(character) { return nil }
  guard let name = characterNames[String(character)] else { throw TlapmBugError() }
  return name
}

func pickle(_ name: String) throws -> String {
  let characters = Array(name)
  var encoded: [String] = []
  var allPlainCharacters = true
  for character in characters {
    let replacement = try getCharacterName(character)
    if let replacement {
      allPlainCharacters = false
      encoded.append(replacement)
    } else {
      encoded.append(String(character))
    }
  }
  let first = characters.first.map(isLetter) ?? false
  let last = characters.last.map(isLetter) ?? false
  if first && last && allPlainCharacters && !forbidden.contains(name) { return name }
  return "a_" + encoded.joined() + "a"
}

private let temporalOperators: [ObligationBuiltin: (String, Int)] = [
  .leadsto: ("Leadsto", 2),
  .enabled: ("ENABLED", 1),
  .cdot: ("\\cdot", 2),
  .actplus: ("-+->", 2),
  .boxTrue: ("[]", 1),
  .boxFalse: ("[]", 1),
  .diamond: ("<>", 1),
]

func getUnprintableError(_ builtin: ObligationBuiltin, _ arity: Int, _ whereMessage: String) -> Error {
  let isFrontend = builtin == .prime || builtin == .strongPrime || builtin == .unchanged
  if isFrontend && arity == 1 { return TlapmBugError() }
  if let temporal = temporalOperators[builtin], temporal.1 == arity {
    return TlaProverError("Unsupported operator `\(temporal.0)`.\n")
  }
  return TlaProverError(whereMessage)
}

struct SplitQuantifier {
  let first: ObligationBound
  let inner: Expr
}

func splitFirstBound(
  _ quantifier: String, _ bounds: [ObligationBound], _ body: Expr
) throws -> SplitQuantifier {
  let first = bounds[0]
  var rest = Array(bounds.dropFirst())
  if let second = rest.first, case .ditto = second.domain {
    var replacement = second
    replacement.domain = first.domain
    rest[0] = replacement
  }
  if rest.isEmpty { return SplitQuantifier(first: first, inner: body) }
  let quantifierValue: ObligationQuantifier = quantifier == "Exists" ? .exists : .forall
  let innerBounds = try rest.map { other -> ObligationBound in
    if case .domain(let expression) = other.domain {
      var shifted = other
      shifted.domain = .domain(try shiftExpr(1, expression))
      return shifted
    }
    return other
  }
  let inner = Expr(
    .quant(quantifierValue, innerBounds, body), location: body.location, isAtomic: false)
  return SplitQuantifier(first: first, inner: inner)
}

enum PrintFactResult<Printed> {
  case printed(Printed)
  case unsupported(TlaUnsupportedError)
}

func printFact<Printed>(
  _ context: ObligationContext, _ print: () throws -> Printed
) throws -> PrintFactResult<Printed> {
  let depth = context.stack.count
  do {
    return .printed(try print())
  } catch let error as TlaUnsupportedError {
    popNames(context, context.stack.count - depth)
    return .unsupported(error)
  }
}

private let maxSuccessors = 1_000_000

func getSuccessorCount(_ integer: String) throws -> Int {
  let digits = integer.drop(while: { !($0 >= "0" && $0 <= "9") && $0 != "-" })
  let prefix = digits.prefix(while: { $0 >= "0" && $0 <= "9" || $0 == "-" })
  let parsed = Int(prefix) ?? 0
  if parsed > maxSuccessors {
    throw TlaUnsupportedError("the numeral \(integer)")
  }
  return parsed
}
