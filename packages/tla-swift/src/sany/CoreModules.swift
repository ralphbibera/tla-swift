/// tla-ts src/sany/core-modules.ts

let tlcGetAll = #"""
  (*                                                                         *)
  (* TLCGet("all") collects the values of every worker thread, indexed by i  *)
  (* and then by worker.  The other workers keep running while it does so,   *)
  (* so the result is not an atomic snapshot: it may combine values that     *)
  (* were never current at the same time.                                    *)

  """#

let tlcGetAllLineCount = 6

nonisolated(unsafe) let sanyStandardModuleNames = OrderedSet<String>([
  "Bags",
  "FiniteSets",
  "Integers",
  "Json",
  "Naturals",
  "Randomization",
  "RealTime",
  "Reals",
  "Sequences",
  "TLC",
  "TLCExt",
  "Toolbox",
  "_CBORTrace",
  "_DotTrace",
  "_JsonTrace",
  "_Possible",
  "_TLAPlusCounterExample",
  "_TLCActionTrace",
  "_TLCTESpec",
  "_TLCTrace",
  "_TLCTracePlain",
])

nonisolated(unsafe) let sany174StandardModuleNames = OrderedSet<String>([
  "FiniteSets",
  "Integers",
  "Naturals",
  "RealTime",
  "Reals",
  "Sequences",
  "TLC",
  "Bags",
  "Randomization",
  "Toolbox",
])

nonisolated(unsafe) let coreStandardModules = OrderedMap<String, String>([
  (
    key: "FiniteSets",
    value: #"""
    ---------------------------- MODULE FiniteSets -----------------------------
    (***************************************************************************)
    (* The two definitions in this standard module are overridden by TLC in    *)
    (* the Java class tlc2.module.FiniteSets.  Each operator is overridden by  *)
    (* the Java method with the same name.                                     *)
    (***************************************************************************)
    LOCAL INSTANCE Naturals
    LOCAL INSTANCE Sequences
      (*************************************************************************)
      (* Imports the definitions from Naturals and Sequences, but doesn't      *)
      (* export them.                                                          *)
      (*************************************************************************)

    IsFiniteSet(S) == 
      (*************************************************************************)
      (* A set S is finite iff there is a finite sequence containing all its   *)
      (* elements.                                                             *)
      (*************************************************************************)
      \E seq \in Seq(S) : \A s \in S : \E n \in 1..Len(seq) : seq[n] = s

    Cardinality(S) ==
      (*************************************************************************)
      (* Cardinality is defined only for finite sets.                          *)
      (*************************************************************************)
      LET CS[T \in SUBSET S] == IF T = {} THEN 0
                                          ELSE 1 + CS[T \ {CHOOSE x : x \in T}]
      IN  CS[S]
    =============================================================================

    """#
  ),
  (
    key: "Integers",
    value: #"""
    -------------------------------- MODULE Integers ----------------------------
    (***************************************************************************)
    (* This module provides dummy definitions of the operators that are        *)
    (* defined by the real Integers module.  It is expected that any tool will *)
    (* provide its own implementations of these operators.  See the book       *)
    (* "Specifying Systems" for the real Integers module.                      *)
    (***************************************************************************)
    (***************************************************************************)
    (* The two definitions here and the definitions imported from the Naturals *)
    (* module are overridden by TLC in the Java class tlc2.module.Integers.    *)
    (* Each operator is overridden by the Java method with the same name,      *)
    (* except that the mappings for the prefix - operator and the TLA+ infix   *)
    (* operators are defined in the static block at the beginning of the Java  *)
    (* class.                                                                  *)
    (***************************************************************************)
    EXTENDS Naturals

    Int  ==  { }
    (***************************************************************************)
    (* This defines the prefix - operator.                                     *)
    (***************************************************************************)
    -. a == 0 - a
    =============================================================================

    """#
  ),
  (
    key: "Naturals",
    value: #"""
    -------------------------------- MODULE Naturals ----------------------------
    (***************************************************************************)
    (* This module provides dummy definitions of the operators that are        *)
    (* defined by the real Naturals module.  It is expected that any tool will *)
    (* provide its own implementations of these operators.  See the book       *)
    (* "Specifying Systems" for the real Naturals module.                      *)
    (***************************************************************************)
    (***************************************************************************)
    (* These definitions are all overridden by TLC in the Java class           *)
    (* tlc2.module.Naturals. Each operator is overridden by the Java method    *)
    (* with the same name, except that the mapping for TLA+ infix operators    *)
    (* is defined in the static block at the beginning of the Java class.      *)
    (***************************************************************************)
    Nat       == { }
    a+b       == {a, b}

    a-b       == CHOOSE n : b + n = a
    a*b       == TRUE
    a^b       == {a, b}
    a<b       ==  a = b
    a>b       ==  a = b
    a \leq b  ==  a = b
    a \geq b  ==  a = b
    (***************************************************************************)
    (* a .. b  is defined to equal  {i \in Int : (a \leq i) /\ (i \leq b)}     *)
    (* where  Int  is the set of all integers.                                 *)
    (*                                                                         *)
    (* a % b  and  a \div b  are defined so that for any integers  a  and  b   *)
    (* with  b > 0 , the following formula is true:                            *)
    (*                                                                         *)
    (*    a  =  b * (a \div b) + (a % b)                                       *)
    (***************************************************************************)
    a % b     ==  {a, b}
    a \div b  ==  {a, b}
    a .. b    ==  {a, b}
    =============================================================================

    """#
  ),
  (
    key: "Sequences",
    value: #"""
    ------------------------------ MODULE Sequences -----------------------------
    (***************************************************************************)
    (* Defines operators on finite sequences, where a sequence of length n is  *)
    (* represented as a function whose domain is the set 1..n (the set         *)
    (* {1, 2, ... , n}).  This is also how TLA+ defines an n-tuple, so         *)
    (* tuples are sequences.                                                   *)
    (***************************************************************************)
    (***************************************************************************)
    (* These definitions are all overridden by TLC in the Java class           *)
    (* tlc2.module.Sequences. Each operator is overridden by the Java method   *)
    (* with the same name, except that the mapping for TLA+ infix operators    *)
    (* is defined in the static block at the beginning of the Java class.      *)
    (***************************************************************************)

    LOCAL INSTANCE Naturals
      (*************************************************************************)
      (* Imports the definitions from Naturals, but doesn't export them.       *)
      (*************************************************************************)
      
    Seq(S) == UNION {[1..n -> S] : n \in Nat}
      (*************************************************************************)
      (* The set of all sequences of elements in S.                            *)
      (*************************************************************************)

    Len(s) == CHOOSE n \in Nat : DOMAIN s = 1..n
      (*************************************************************************)
      (* The length of sequence s.                                             *)
      (*************************************************************************)

    s \o t == [i \in 1..(Len(s) + Len(t)) |-> IF i \leq Len(s) THEN s[i]
                                                               ELSE t[i-Len(s)]]
      (*************************************************************************)
      (* The sequence obtained by concatenating sequences s and t.             *)
      (*************************************************************************)

    Append(s, e) == s \o <<e>>
      (**************************************************************************)
      (* The sequence obtained by appending element e to the end of sequence s. *)
      (**************************************************************************)

    Head(s) == s[1]
    Tail(s) == CASE s # << >> -> [i \in 1..(Len(s)-1) |-> s[i+1]]
      (*************************************************************************)
      (* The usual head (first) and tail (rest) operators. (Definition of Tail *)
      (* changed on 4 Jun 2013 because original defined Tail(<< >>) = << >> .  *)
      (*************************************************************************)

    SubSeq(s, m, n) == [i \in 1..(1+n-m) |-> s[i+m-1]]
      (*************************************************************************)
      (* The sequence <<s[m], s[m+1], ... , s[n]>>.                            *)
      (*************************************************************************)
      
    SelectSeq(s, Test(_)) == 
      (*************************************************************************)
      (* The subsequence of s consisting of all elements s[i] such that        *)
      (* Test(s[i]) is true.                                                   *)
      (*************************************************************************)
      LET F[i \in 0..Len(s)] == 
            (*******************************************************************)
            (* F[i] equals SelectSeq(SubSeq(s, 1, i), Test) .                  *)
            (*******************************************************************)
            IF i = 0 THEN << >>
                     ELSE IF Test(s[i]) THEN Append(F[i-1], s[i])
                                        ELSE F[i-1]
      IN F[Len(s)]
    =============================================================================

    """#
  ),
  (
    key: "TLC",
    value: #"""
    ------------------------------- MODULE TLC ----------------------------------
    (***************************************************************************)
    (* This is a standard module for use with the TLC model checker.           *)
    (* Operators not explained by comments here are explained in the book      *)
    (* "Specifying Systems".                                                   *)
    (*                                                                         *)
    (* The definitions of all the operators in this module are overridden by   *)
    (* TLC with methods defined in the Java class tlc2.module.TLC.  Each       *)
    (* definition is overridden with the method of the same name, except that  *)
    (* the mapping from infix operators to Java methods is specified in the    *)
    (* static block at the beginning of the Java class.                        *)
    (***************************************************************************)
    LOCAL INSTANCE Naturals
    LOCAL INSTANCE Sequences
    LOCAL INSTANCE FiniteSets
    -----------------------------------------------------------------------------
    Print(out, val) == val
    PrintT(out) == TRUE
       (************************************************************************)
       (* This expression equals TRUE, but evaluating it causes TLC to print   *)
       (* the value of out.                                                    *)
       (************************************************************************)
       
    Assert(val, out) == IF val = TRUE THEN TRUE
                                      ELSE CHOOSE v : TRUE
    JavaTime == CHOOSE n : n \in Nat

    (***************************************************************************)
    (* TLC can read and set a special list of values while evaluating          *)
    (* expressions using the operators TLCSet and TLCGet.  When TLC evaluates  *)
    (* TLCSet(i,v), for any positive integer i and arbitrary value v, it       *)
    (* obtains the value TRUE and sets element number i of the list to v.      *)
    (* When TLC evaluates TLCGet(i), the value it obtains is the current value *)
    (* of the element number i of this list.                                   *)
    (*                                                                         *)
    (* One use of this feature is to check TLC's progress during long          *)
    (* computations.  For example, suppose TLC is evaluating a formula         *)
    (* \A x \in S : P where S is a large set, so it evaluates P many times.    *)
    (* You can use TLCGet, TLCSet, and Print to print something after every    *)
    (* 1000 times TLC evaluates P.                                             *)
    (*                                                                         *)
    (* As explained in the description of the TLCEval operator below, you may  *)
    (* also want to use this feature to count how many times TLC is evaluating *)
    (* an expression e.  To use value number i as the counter, just replace e  *)
    (* by                                                                      *)
    (*                                                                         *)
    (*   IF TLCSet(i, TLCGet(i)+1) THEN e ELSE 42                              *)
    (*                                                                         *)
    (* (The ELSE expression is never evaluated.)                               *)
    (*                                                                         *)
    (* TLCGet accepts some pre-defined string values to query TLC state. The   *)
    (* values are as follows:                                                  *)
    (*                                                                         *)
    (*   - TLCGet("distinct") evaluates to the total number of distinct states *)
    (*     found by TLC so far, globally.                                      *)
    (*   - TLCGet("queue") evaluates to the number of states currently in the  *)
    (*     queue to be checked.                                                *)
    (*   - TLCGet("duration") evaluates to the number of seconds elapsed since *)
    (*     model checking began.                                               *)
    (*   - TLCGet("diameter") evaluates to the length of the longest behavior  *)
    (*     found by TLC so far, globally (equals one in the initial predicate).*)
    (*   - TLCGet("level") is the length of the current behavior (equals zero  *)
    (*     in the evaluation of the initial predicate).                        *)
    (*                                                                         *)
    (* For reasons of efficiency, TLCGet and TLCSet behave somewhat strangely  *)
    (* when TLC is run with multiple worker threads.  Each worker thread       *)
    (* maintains its own individual copy of the list of values on which it     *)
    (* evaluates TLCGet and TLCSet.  The worker threads are activated only     *)
    (* after the computation and invariance checking of the initial states.    *)
    (* Before then, evaluating TLCSet(i,v) sets the element i of the list      *)
    (* maintained by all threads.  Thus, the lists of all the worker threads   *)
    (* can be initialized by putting the appropriate TLCSet expression in an   *)
    (* ASSUME expression or in the initial predicate.                          *)
    (*                                                                         *)
    (* TLCGet("all") collects the values of every worker thread, indexed by i  *)
    (* and then by worker.  The other workers keep running while it does so,   *)
    (* so the result is not an atomic snapshot: it may combine values that     *)
    (* were never current at the same time.                                    *)
    (***************************************************************************)
    TLCGet(i) == CHOOSE n : TRUE
    TLCSet(i, v) == TRUE
    -----------------------------------------------------------------------------
    d :> e == [x \in {d} |-> e]
    f @@ g == [x \in (DOMAIN f) \cup (DOMAIN g) |->
                IF x \in DOMAIN f THEN f[x] ELSE g[x]]
    Permutations(S) == 
       {f \in [S -> S] : \A w \in S : \E v \in S : f[v]=w}
    -----------------------------------------------------------------------------
    (***************************************************************************)
    (* In the following definition, we use Op as the formal parameter rather   *)
    (* than \prec because TLC Version 1 can't handle infix formal parameters.  *)
    (***************************************************************************)
    SortSeq(s, Op(_, _)) ==
        LET Perm == CHOOSE p \in Permutations(1 .. Len(s)) :
                      \A i, j \in 1..Len(s) : 
                         (i < j) => Op(s[p[i]], s[p[j]]) \/ (s[p[i]] = s[p[j]])
        IN  [i \in 1..Len(s) |-> s[Perm[i]]]

    (***************************************************************************)
    (* TLC evaluates RandomElement(S) to be a pseudo-randomly chosen element   *)
    (* of the set S, where each element of S is chosen with equal probability. *)
    (* This feature was added to enable the computation of statistical         *)
    (* properties of a specification's executions by running TLC in simulation *)
    (* mode.  We don't know if anyone has ever done this.                      *)
    (*                                                                         *)
    (* In breadth-first search model checking, the pseudo-random choices made  *)
    (* when computing possible steps satisfying the next-state relation are    *)
    (* determined by the first state of the step.  Thus, the choices made for  *)
    (* a particular state will be the same in successive runs of TLC.  This is *)
    (* done to permit TLC to generate an error trace if an error is found.     *)
    (* This applies only when TLC is run in breadth-first search mode.  The    *)
    (* random choices made in simulation mode are independent of the state for *)
    (* which they are made.                                                    *)
    (***************************************************************************)
    RandomElement(s) == CHOOSE x \in s : TRUE

    (***************************************************************************)
    (* The constant value Any has the special property that, for any value v,  *)
    (* TLC evaluates the expression  v \in Any  to equal TRUE.  The special    *)
    (* value Any was introduced because TLA+ originally allowed only functions *)
    (* to be defined recursively, and it was sometimes convenient to define a  *)
    (* function with domain Any.  It is retained for backwards compatibility.  *)
    (***************************************************************************)
    Any == CHOOSE x : TRUE

    ToString(v) == (CHOOSE x \in [a : v, b : STRING] : TRUE).b
       (************************************************************************)
       (* This equals a string that is the TLA+ representation of the value    *)
       (* that TLC obtains by evaluating v.                                    *)
       (************************************************************************)

    (***************************************************************************)
    (* TLC often uses lazy evaluation.  For example, it may not enumerate the  *)
    (* elements of a set of the form {x \in T : P(x)} unless it has to; and it *)
    (* doesn't have to if it only needs to check if an element e is in that    *)
    (* set.  (TLC can do that by evaluating x \in T and P(e).) TLC uses        *)
    (* heuristics to determine when it should completely evaluate an           *)
    (* expression.  Those heuristics work well most of the time.  However,     *)
    (* sometimes lazy evaluation can result in the expression ultimately being *)
    (* evaluated multiple times instead of just once.  This can especially be  *)
    (* a problem when evaluating a recursively defined operator.  You can get  *)
    (* TLC to fully evaluate an expression exp and not use lazy evaluation by  *)
    (* replacing exp with TLCEval(exp).                                        *)
    (*                                                                         *)
    (* If TLC is taking a long time to evaluate something, you can check if    *)
    (* lazy evaluation is the source of the problem by using the TLCSet and    *)
    (* TLCGet operators to count how many times expressions are being          *)
    (* evaluated.                                                              *)
    (***************************************************************************)
    TLCEval(v) == v

    =============================================================================
    """#
  ),
])
