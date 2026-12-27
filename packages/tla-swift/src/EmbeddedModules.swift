// Generated from packages/tla-swift/modules. Keeps standard modules available in a copied binary.
enum EmbeddedModules {
  static let sources: [String: String] = [
  "Bags": #"""
----------------------------- MODULE Bags --------------------------------
(**************************************************************************)
(* A bag, also called a multiset, is a set that can contain multiple      *)
(* copies of the same element.  A bag can have infinitely many elements,  *)
(* but only finitely many copies of any single element.                   *)
(*                                                                        *)
(* We represent a bag in the usual way as a function whose range is a     *)
(* subset of the positive integers.  An element e belongs to bag B iff e  *)
(* is in the domain of B, in which case bag B contains B[e] copies of e.  *)
(**************************************************************************)
(**************************************************************************)
(* All these definitions other than SubBag are overridden by TLC in the   *)
(* Java class tlc2.module.Bags. Each operator is overridden by the Java   *)
(* method with the same name, except that the mapping for TLA+ infix      *)
(* operators is defined in the static block at the beginning of the Java  *)
(* class.                                                                 *)
(**************************************************************************)
LOCAL INSTANCE Naturals

IsABag(B) == 
  (************************************************************************)
  (* True iff B is a bag.                                                 *)
  (************************************************************************)
  B \in [DOMAIN B -> {n \in Nat : n > 0}]

BagToSet(B) == DOMAIN B
  (************************************************************************)
  (* The set of elements at least one copy of which is in B.              *)
  (************************************************************************)

SetToBag(S) == [e \in S |-> 1]
  (************************************************************************)
  (* The bag that contains one copy of every element of the set S.        *)
  (************************************************************************)
  
BagIn(e,B) == e \in BagToSet(B)
  (************************************************************************)
  (* The \in operator for bags.                                           *)
  (************************************************************************)

EmptyBag == SetToBag({})

B1 (+) B2  ==
  (************************************************************************)
  (* The union of bags B1 and B2.                                         *)
  (************************************************************************)
  [e \in (DOMAIN B1) \cup (DOMAIN B2) |->
      (IF e \in DOMAIN B1 THEN B1[e] ELSE 0) 
    + (IF e \in DOMAIN B2 THEN B2[e] ELSE 0) ]
  
B1 (-) B2  ==
  (************************************************************************)
  (* The bag B1 with the elements of B2 removed--that is, with one copy   *)
  (* of an element removed from B1 for each copy of the same element in   *)
  (* B2.  If B2 has at least as many copies of e as B1, then B1 (-) B2    *)
  (* has no copies of e.                                                  *)
  (************************************************************************)
  LET B == [e \in DOMAIN B1 |-> IF e \in DOMAIN B2 THEN B1[e] - B2[e]
                                                   ELSE B1[e]]
  IN  [e \in {d \in DOMAIN B : B[d] > 0} |-> B[e]]

LOCAL Sum(f) ==
        (******************************************************************)
        (* The sum of f[x] for all x in DOMAIN f.  The definition assumes *)
        (* that f is a Nat-valued function and that f[x] equals 0 for all *)
        (* but a finite number of elements x in DOMAIN f.                 *)
        (******************************************************************)
        LET DSum[S \in SUBSET DOMAIN f] ==
               LET elt == CHOOSE e \in S : TRUE
               IN  IF S = {} THEN 0
                             ELSE f[elt] + DSum[S \ {elt}]
        IN  DSum[DOMAIN f]

BagUnion(S) ==
  (************************************************************************)
  (* The bag union of all elements of the set S of bags.                  *)
  (************************************************************************)
  [e \in UNION {BagToSet(B) : B \in S} |->
    Sum( [B \in S |-> IF BagIn(e, B) THEN B[e] ELSE 0] ) ]

B1 \sqsubseteq B2  ==
  (************************************************************************)
  (* The subset operator for bags.  B1 \sqsubseteq B2 iff, for all e, bag *)
  (* B2 has at least as many copies of e as bag B1 does.                  *)
  (************************************************************************)
  /\ (DOMAIN B1) \subseteq (DOMAIN B2)
  /\ \A e \in DOMAIN B1 : B1[e] \leq B2[e]

SubBag(B) ==
  (************************************************************************)
  (* The set of all subbags of bag B.                                     *)
  (*                                                                      *)
  (* The following definition is not the one described in the TLA+ book,  *)
  (* but rather one that TLC can evaluate.                                *)
  (************************************************************************)

  LET RemoveFromDom(x, f) == [y \in (DOMAIN f) \ {x} |-> f[y]]
      Combine(x, BagSet) == 
         BagSet \cup
          {[y \in (DOMAIN f) \cup {x} |-> IF y = x THEN i ELSE f[y]] :
                f \in BagSet, i \in 1..B[x]}
      Biggest == LET Range == {B[x] : x \in DOMAIN B}
                 IN  IF Range = {} THEN 0
                                   ELSE CHOOSE r \in Range :
                                           \A s \in Range : r \geq s
      RSB[BB \in UNION {[S -> 1..Biggest] : S \in SUBSET DOMAIN B}] ==
        IF BB = << >> THEN {<< >>}
                      ELSE LET x == CHOOSE x \in DOMAIN BB : TRUE
                           IN  Combine(x, RSB[RemoveFromDom(x, BB)])
  IN RSB[B]

  (*******************  Here is the definition from the TLA+ book. ********
  LET AllBagsOfSubset == 
        (******************************************************************)
        (* The set of all bags SB such that BagToSet(SB) \subseteq        *)
        (* BagToSet(B).                                                   *)
        (******************************************************************)
        UNION {[SB -> {n \in Nat : n > 0}] : SB \in SUBSET BagToSet(B)}  
  IN  {SB \in AllBagsOfSubset : \A e \in DOMAIN SB : SB[e] \leq B[e]}
  ***************************************************************************)

BagOfAll(F(_), B) ==
  (************************************************************************)
  (* The bag analog of the set {F(x) : x \in B} for a set B. It's the bag *)
  (* that contains, for each element e of B, one copy of F(e) for every   *)
  (* copy of e in B. This defines a bag iff, for any value v, the set of  *)
  (* e in B such that F(e) = v is finite.                                 *)
  (************************************************************************)
  [e \in {F(d) : d \in BagToSet(B)} |-> 
     Sum( [d \in BagToSet(B) |-> IF F(d) = e THEN B[d] ELSE 0] ) ]

BagCardinality(B) ==
  (************************************************************************)
  (* If B is a finite bag (one such that BagToSet(B) is a finite set),    *)
  (* then this is its cardinality (the total number of copies of elements *)
  (* in B).  Its value is unspecified if B is infinite.                   *)
  (************************************************************************)
  Sum(B)

CopiesIn(e, B) ==
  (************************************************************************)
  (* If B is a bag, then CopiesIn(e, B) is the number of copies of e in   *)
  (* B. If ~BagIn(e, B), then CopiesIn(e, B) = 0.                         *)
  (************************************************************************)
  IF BagIn(e, B) THEN B[e] ELSE 0
=============================================================================

(* Last modified on Fri 26 Jan 2007 at  8:45:03 PST by lamport *)

 6 Apr 99 : Modified version for standard module set
 7 Dec 98 : Corrected error found by Stephan Merz.
 6 Dec 98 : Modified comments based on suggestions by Lyle Ramshaw.
 5 Dec 98 : Initial version.
"""#,
  "BagsExt": #"""
------------------------------ MODULE BagsExt ------------------------------
(***************************************************************************)
(* Additional operators on bags (multisets).                               *)
(*                                                                         *)
(* Bags represent multisets - collections where elements can appear        *)
(* multiple times. In TLA+, bags are represented as functions from         *)
(* elements to positive natural numbers, where bag[x] gives the            *)
(* multiplicity (count) of element x.                                      *)
(*                                                                         *)
(* This module extends the standard Bags module with:                      *)
(*   - Element manipulation (add, remove individual/all occurrences)       *)
(*   - Folding operations (generalized aggregation over bag elements)      *)
(*   - Arithmetic operations (sum, product of bag elements)                *)
(*                                                                         *)
(* Example bag representation:                                             *)
(*   The bag {| 1, 1, 2, 3, 3, 3 |} is represented as:                     *)
(*   (1 :> 2) @@ (2 :> 1) @@ (3 :> 3)                                      *)
(***************************************************************************)

LOCAL INSTANCE Bags
LOCAL INSTANCE Integers
LOCAL INSTANCE Folds

(***************************************************************************)
(* Add one occurrence of element x to bag B.                               *)
(*                                                                         *)
(* Increases the multiplicity of x by 1. If x is not in the bag,           *)
(* adds it with multiplicity 1.                                            *)
(*                                                                         *)
(* This is equivalent to B (+) SetToBag({x}.                               *)
(*                                                                         *)
(* Examples:                                                               *)
(*   BagAdd((1 :> 2) @@ (2 :> 1), 1) = (1 :> 3) @@ (2 :> 1)                *)
(*   BagAdd((1 :> 2) @@ (2 :> 1), 3) = (1 :> 2) @@ (2 :> 1) @@ (3 :> 1)    *)
(***************************************************************************)
BagAdd(B, x) ==
   IF x \in DOMAIN B
   THEN [e \in DOMAIN B |-> IF e=x THEN B[e]+1 ELSE B[e]]
   ELSE [e \in DOMAIN B \union {x} |-> IF e=x THEN 1 ELSE B[e]]

(***************************************************************************)
(* Remove one occurrence of element x from bag B.                          *)
(*                                                                         *)
(* Decreases the multiplicity of x by 1. If x has multiplicity 1,          *)
(* removes it entirely from the bag. If x is not in the bag, equals        *)
(* the bag unchanged.                                                      *)
(*                                                                         *)
(* This is equivalent to B (-) SetToBag({x}).                              *)
(*                                                                         *)
(* Examples:                                                               *)
(*   BagRemove((1 :> 2) @@ (2 :> 1), 1) = (1 :> 1) @@ (2 :> 1)             *)
(*   BagRemove((1 :> 1) @@ (2 :> 1), 1) = (2 :> 1)                         *)
(*   BagRemove((1 :> 2) @@ (2 :> 1), 3) = (1 :> 2) @@ (2 :> 1)             *)
(***************************************************************************)
BagRemove(B,x) ==
   IF x \in DOMAIN B
   THEN IF B[x] = 1
        THEN [e \in DOMAIN B \ {x} |-> B[e]]
        ELSE [e \in DOMAIN B |-> IF e=x THEN B[e]-1 ELSE B[e]]
   ELSE B

(***************************************************************************)
(* Remove all occurrences of element x from bag B.                         *)
(*                                                                         *)
(* Completely removes element x from the bag, regardless of its            *)
(* multiplicity. If x is not in the bag, returns the bag unchanged.        *)
(*                                                                         *)
(* Examples:                                                               *)
(*   BagRemoveAll((1 :> 3) @@ (2 :> 1), 1) = (2 :> 1)                      *)
(*   BagRemoveAll((1 :> 3) @@ (2 :> 1), 3) = (1 :> 3) @@ (2 :> 1)          *)
(***************************************************************************)
BagRemoveAll(B,x) ==
   [e \in DOMAIN B \ {x} |-> B[e]]
 
(***********************************************************************)
(* Fold operation op over the images through f of all elements of bag  *)
(* B, starting from base. The parameter choose indicates the order in  *)
(* which elements of the bag are processed; all replicas of an element *)
(* are processed consecutively.                                        *)
(*                                                                     *)
(* Examples:                                                           *)
(*    MapThenFoldBag(LAMBDA x,y : x+y,                                 *)
(*                   0,                                                *)
(*                   LAMBDA x: 1,                                      *)
(*                   LAMBDA B : CHOOSE x \in DOMAIN B : TRUE,          *)
(*                   (1 :> 2) @@ (2 :> 1) @@ (3 :> 3)) = 6             *)
(*                                                                     *)
(*    MapThenFoldBag(LAMBDA x,y : x \o y,                              *)
(*                   << >>,                                            *)
(*                   LAMBDA x: << x >>,                                *)
(*                   LAMBDA S: CHOOSE x \in S : \A y \in S : x <= y,   *)
(*                   (1 :> 2) @@ (2 :> 1) @@ (3 :> 3))                 *)
(*                 = <<1,1,2,3,3,3>>                                   *)
(*                                                                     *)
(*    The fifth argument represents the bag {| 1, 1, 2, 3, 3, 3 |}.    *)
(*    The first example counts the elements of the bag.                *)
(*    The second example computes a sorted sequence of all elements    *)
(*    of the bag. It is brittle because concatenation of sequences is  *)
(*    non-commutative, and the result therefore relies on the          *)
(*    definition of MapThenFoldSet.                                    *)
(***********************************************************************)
 MapThenFoldBag(op(_,_), base, f(_), choose(_), B) ==
    LET handle(x) ==  \* handle all occurrences of x in B
        LET pow[n \in Nat \ {0}] ==
            op(IF n=1 THEN base ELSE pow[n-1], f(x))
        IN  pow[B[x]]
    IN  MapThenFoldSet(op, base, handle,
                       LAMBDA S : CHOOSE x \in S : TRUE,
                       DOMAIN B)

(************************************************************************)
(* Fold op over all elements of bag B, starting with value base.        *)
(*                                                                      *)
(* Example:                                                             *)
(*    FoldBag(LAMBDA x,y : x+y,                                         *)
(*            0,                                                        *)
(*            (1 :> 2) @@ (2 :> 1) @@ (3 :> 3)) = 13                    *)
(*    The third argument represents the bag {| 1, 1, 2, 3, 3, 3 |}.     *)
(************************************************************************)
FoldBag(op(_,_), base, B) ==
   MapThenFoldBag(op, base, LAMBDA x: x, LAMBDA S : CHOOSE x \in S : TRUE, B)

(************************************************************************)
(* Compute the sum of the elements of B.                                *)
(************************************************************************)
SumBag(B) ==
   FoldBag(LAMBDA x,y : x+y, 0, B)

(************************************************************************)
(* Compute the product of the elements of B.                            *)
(************************************************************************)
ProductBag(B) ==
   FoldBag(LAMBDA x,y : x*y, 1, B)

=============================================================================
"""#,
  "Bitwise": #"""
------------------------------- MODULE Bitwise -------------------------------
LOCAL INSTANCE Integers

\* https://en.wikipedia.org/wiki/Bitwise_operation#Mathematical_equivalents
RECURSIVE And(_,_,_,_)
LOCAL And(x,y,n,m) == 
        LET exp == 2^n
        IN IF m = 0 
           THEN 0
           ELSE exp * ((x \div exp) % 2) * ((y \div exp) % 2) 
                    + And(x,y,n+1,m \div 2)

(***************************************************************************)
(* Bitwise AND of (non-negative) x and y (defined for Nat \cup {0}).       *)
(***************************************************************************)
x & y == 
    IF x >= y THEN And(x, y, 0, x) ELSE And(y, x, 0, y) \* Infix variant of And(x,y)

-------------------------------------------------------------------------------

RECURSIVE Or(_,_,_,_)
LOCAL Or(x,y,n,m) == 
        LET exp == 2^n
            xdm == (x \div exp) % 2
            ydm == (y \div exp) % 2
        IN IF m = 0 
           THEN 0
           ELSE exp * (((xdm + ydm) + (xdm * ydm)) % 2)
                        + Or(x,y,n+1,m \div 2)

(***************************************************************************)
(* Bitwise OR of (non-negative) x and y (defined for Nat \cup {0}).        *)
(***************************************************************************)
x | y == 
    IF x >= y THEN Or(x, y, 0, x) ELSE Or(y, x, 0, y) \* Infix variant of Or(x,y)

-------------------------------------------------------------------------------

RECURSIVE Xor(_,_,_,_)
LOCAL Xor(x,y,n,m) == 
        LET exp == 2^n
        IN IF m = 0 
           THEN 0
           ELSE exp * (((x \div exp) + (y \div exp)) % 2) 
                    + Xor(x,y,n+1,m \div 2)

(***************************************************************************)
(* Bitwise XOR of (non-negative) x and y (defined for Nat \cup {0}).       *)
(***************************************************************************)
x ^^ y ==   \* single "^" already taken by Naturals.tla
    IF x >= y THEN Xor(x, y, 0, x) ELSE Xor(y, x, 0, y) \* Infix variant of Xor(x,y)

-------------------------------------------------------------------------------

RECURSIVE NotR(_,_,_)
LOCAL NotR(x,n,m) == 
    LET exp == 2^n
        xdm == (x \div exp) % 2
    IN IF m = 0 
        THEN 0
        ELSE exp * ((xdm + 1) % 2)
                    + NotR(x,n+1,m \div 2)

(***************************************************************************)
(* Bitwise NOT of (non-negative) x (defined for Nat \cup {0}).             *)
(***************************************************************************)
Not(a) ==
    NotR(a,0,a)

-------------------------------------------------------------------------------

(***************************************************************************)
(* Logical bit-shifting the (non-negative) n by pos positions to the right *)
(* shifting zeros in from the left/MSB (defined for Nat \cup {0}).         *)
(***************************************************************************)
RECURSIVE shiftR(_,_)
shiftR(n,pos) == 
    IF pos = 0 
    THEN n
    ELSE LET odd(z) == z % 2 = 1
             m == IF odd(n) THEN (n-1) \div 2 ELSE n \div 2
         IN shiftR(m, pos - 1)

=============================================================================
\* Modification History
\* Last modified Thu April 25 10:56:12 CEST 2018 by markus
\* Created Mon May 16 15:09:18 CEST 2016 by markus
"""#,
  "CBOR": #"""
-------------------------------- MODULE CBOR --------------------------------
(***************************************************************************)
(* Encodes TLA+ values as CBOR (RFC 8949) and decodes them back.             *)
(* CBORSerialize and CBORDeserialize exchange values through files.         *)
(* Public ToCBOR and FromCBOR work in memory, without file I/O.             *)
(* ToCBOR returns a sequence of integers in 0..255, one per encoded byte.   *)
(* Use its length to check message sizes, or FromCBOR to interpret bytes.  *)
(*                                                                         *)
(* In a module that uses CBOR:                                              *)
(*   EXTENDS Naturals, Sequences, CBOR                                     *)
(*   Message == [id |-> 1, payload |-> <<TRUE, FALSE>>]                    *)
(*   Fits == Len(ToCBOR(Message)) <= 1024                                  *)
(*   Decoded == FromCBOR(<<130, 1, 245>>)   \* equals <<1, TRUE>>         *)
(*                                                                         *)
(* For files, using the same imports and Message definition:               *)
(*   WriteMessage == CBORSerialize("/tmp/message.cbor", Message)           *)
(*   ReadMessage == CBORDeserialize("/tmp/message.cbor")                   *)
(*                                                                         *)
(* Requires CommunityModules.jar or CommunityModules-deps.jar on TLC's    *)
(* classpath. See README.md for setup.                                     *)
(* Values must be finite and encodable: integers within TLC's range and    *)
(* strings of valid Unicode.  Set elements and function arguments must be  *)
(* comparable by TLC for FromCBOR(ToCBOR(v)) = v to hold.  Deep nesting    *)
(* can exhaust the JVM stack, which a larger -Xss setting can relieve.     *)
(***************************************************************************)

LOCAL INSTANCE TLC

(***************************************************************************)
(* The CBOR encoding of value as a sequence of integers in 0..255, one     *)
(* per byte.  Sets use tag 258, model values tag 39, and functions that    *)
(* are neither sequences nor records tag 33000 (registered with IANA).     *)
(* Equal values give identical bytes.  TLC reports an error if value       *)
(* cannot be encoded.                                                      *)
(***************************************************************************)
ToCBOR(value) ==
  Assert(FALSE, "ToCBOR needs CommunityModules.jar on TLC's classpath.")

(***************************************************************************)
(* The TLA+ value of the CBOR data item in bytes, a sequence of integers   *)
(* in 0..255.  TLC reports an error for malformed input and for anything   *)
(* it cannot represent, such as floats or a model value it does not know.  *)
(***************************************************************************)
FromCBOR(bytes) ==
  Assert(FALSE, "FromCBOR needs CommunityModules.jar on TLC's classpath.")

(***************************************************************************)
(* Writes the bytes of ToCBOR(value) to the file absoluteFilename and      *)
(* equals TRUE.  Creates missing parent directories and replaces an        *)
(* existing file.  If value cannot be encoded, TLC reports an error and    *)
(* leaves the file untouched.                                              *)
(***************************************************************************)
CBORSerialize(absoluteFilename, value) ==
  Assert(FALSE, "CBORSerialize needs CommunityModules.jar on TLC's classpath.")

(***************************************************************************)
(* FromCBOR applied to the bytes of the file absoluteFilename.  A          *)
(* definition without parameters is constant-level, so TLC reuses its      *)
(* value instead of reading the file again in each state.                  *)
(***************************************************************************)
CBORDeserialize(absoluteFilename) ==
  Assert(FALSE, "CBORDeserialize needs CommunityModules.jar on TLC's classpath.")

=============================================================================
"""#,
  "CSV": #"""
-------------------------------- MODULE CSV --------------------------------
(***************************************************************************)
(* This module provides operators for reading and writing CSV (Comma       *)
(* Separated Values) files. These operators are overridden by Java         *)
(* implementations that perform the actual file I/O operations.            *)
(*                                                                         *)
(* The CSV module is particularly useful for:                              *)
(*   - Logging TLA+ values during model checking                           *)
(*   - Exporting computation results for analysis                          *)
(*   - Creating test data files                                            *)
(*   - Interfacing with external data processing tools                     *)
(*                                                                         *)
(* Note: All operators in this module evaluate to TRUE in TLA+ but         *)
(* perform side effects when executed by TLC with the Java overrides.      *)
(***************************************************************************)

LOCAL INSTANCE TLC
LOCAL INSTANCE Integers
  (*************************************************************************)
  (* Imports the definitions from the modules, but doesn't export them.    *)
  (*************************************************************************)

(***************************************************************************)
(* Writes a sequence of values to a CSV file using a format template.      *)
(*                                                                         *)
(* Parameters:                                                             *)
(*   - template: Printf-style format string with placeholders              *)
(*   - val: Sequence of values to write                                    *)
(*   - file: Absolute path to the output file                              *)
(*                                                                         *)
(* The template uses Java's String.format syntax:                          *)
(*   - %1$s refers to the first element in val                             *)
(*   - %2$s refers to the second element in val, etc.                      *)
(*                                                                         *)
(* Example:                                                                *)
(*   CSVWrite("%1$s#%2$s#%3$s",                                            *)
(*            <<"abc", 42, {"x", "y"}>>,                                   *)
(*            "/tmp/output.csv")                                           *)
(*   Writes: "abc#42#{\"x\", \"y\"}" to /tmp/output.csv                    *)
(***************************************************************************)
CSVWrite(template, val, file) == 
   TRUE

(***************************************************************************)
(* Writes a record to a CSV file with optional headers.                    *)
(*                                                                         *)
(* Parameters:                                                             *)
(*   - record: A record (function) to write                                *)
(*   - delim: Field delimiter string                                       *)
(*   - headers: Boolean indicating whether to write headers                *)
(*   - file: Absolute path to the output file                              *)
(*                                                                         *)
(* If headers is TRUE and the file is empty, field names are written       *)
(* as the first row. The record values are then written as a data row.     *)
(*                                                                         *)
(* Example:                                                                *)
(*   CSVWriteRecord([name |-> "Alice", age |-> 30],                        *)
(*                  ",",                                                   *)
(*                  CSVRecords("/tmp/people.csv") = 0,                     *)
(*                  "/tmp/people.csv")                                     *)
(*   First call writes: "name,age" then "Alice,30"                         *)
(*   Subsequent calls write only data rows                                 *)
(***************************************************************************)
CSVWriteRecord(record, delim, headers, file) == 
   TRUE

(***************************************************************************)
(* Reads a CSV file and returns the data as a sequence of records.         *)
(*                                                                         *)
(* Parameters:                                                             *)
(*   - columns: Sequence of column names for the records                   *)
(*   - delimiter: Field delimiter character                                *)
(*   - file: Absolute path to the input file                               *)
(*                                                                         *)
(* Returns a sequence where each element is a record mapping column        *)
(* names to their string values. All values are strings and must be        *)
(* converted if numeric processing is needed.                              *)
(*                                                                         *)
(* Example:                                                                *)
(*   CSVRead(<<"name", "age", "city">>, ",", "/tmp/people.csv")            *)
(*   might return:                                                         *)
(*   <<[name |-> "Alice", age |-> "30", city |-> "NYC"],                   *)
(*     [name |-> "Bob", age |-> "25", city |-> "LA"]>>                     *)
(***************************************************************************)
CSVRead(columns, delimiter, file) == 
   TRUE

(***************************************************************************)
(* Returns the number of records in a CSV file.                           *)
(*                                                                         *)
(* This includes all rows in the file, including any header row.          *)
(* For files that don't exist, returns 0.                                 *)
(*                                                                         *)
(* Example:                                                                *)
(*   CSVRecords("/tmp/data.csv") = 5  \* File has 5 rows                  *)
(*   CSVRecords("/nonexistent.csv") = 0                                   *)
(***************************************************************************)
CSVRecords(file) == 
   CHOOSE n : n \in Nat

============================================================================
"""#,
  "Combinatorics": #"""
------------------------- MODULE Combinatorics -------------------------
EXTENDS Naturals

factorial[n \in Nat] == 
    IF n = 0 THEN 1 ELSE n * factorial[n-1]

choose(n, k) ==
    factorial[n] \div (factorial[k] * factorial[n - k])

=========================================================================
"""#,
  "DyadicRationals": #"""
-------------------------- MODULE DyadicRationals ---------------------------
\* https://en.wikipedia.org/wiki/Dyadic_rational
LOCAL INSTANCE FiniteSets
LOCAL INSTANCE Integers
LOCAL INSTANCE Sequences
LOCAL INSTANCE FiniteSetsExt
LOCAL INSTANCE TLC

LOCAL Divides(p, q) == 
    \E d \in 1..q : q = p * d

LOCAL Divisors(q) ==
    {d \in 1..q : Divides(d, q)}

LOCAL GCD(n, m) ==
    Max(Divisors(n) \cap Divisors(m))

------------------------------------------------------------------------------

LOCAL Rational(num, den) ==
    [num |-> num, den |-> den]

LOCAL Reduce(p) ==
    LET gcd == GCD(p.num, p.den)
    IN  IF gcd = 1 THEN p
        ELSE Rational(p.num \div gcd, p.den \div gcd)

IsDyadicRational(r) ==
    \E i \in 0..r.den: 2^i = r.den 

Zero == Rational(0,1)

One == Rational(1,1)

Add(p, q) ==
    IF p = Zero THEN q ELSE
    LET lcn == Max({p.den, q.den}) \* shortcut because dyadic!
        qq == Rational(q.num * (lcn \div q.den), q.den * (lcn \div q.den))
        pp == Rational(p.num * (lcn \div p.den), p.den * (lcn \div p.den))
    IN Reduce(Rational(qq.num + pp.num, lcn))

Half(p) ==
    Reduce(Rational(p.num, p.den * 2))

PrettyPrint(p) ==
    IF p = Zero THEN "0" ELSE
    IF p = One THEN "1" ELSE
    ToString(p.num) \o "/" \o ToString(p.den)

===============================================================================
\* Modification History
\* Last modified Mon Dec 27 17:52:54 PST 2021 by Markus Kuppe
\* Created Sun Dec 26 01:36:40 PDT 2021 by Markus Kuppe
"""#,
  "FiniteSets": #"""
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
"""#,
  "FiniteSetsExt": #"""
--------------------------- MODULE FiniteSetsExt ---------------------------
EXTENDS Integers, FiniteSets, Folds, Functions \* Replace with LOCAL INSTANCE when https://github.com/tlaplus/tlapm/issues/119 is resolved.
\* LOCAL INSTANCE Integers
\* LOCAL INSTANCE FiniteSets

(*************************************************************************)
(* Fold op over the elements of set using base as starting value.        *)
(*                                                                       *)
(* Example:                                                              *)
(*         FoldSet(LAMBA x,y : x + y, 0, 0 .. 10) = 55                   *)
(*************************************************************************)
FoldSet(op(_,_), base, set) ==
   MapThenFoldSet(op, base, LAMBDA x : x, LAMBDA s : CHOOSE x \in s : TRUE, set)

(*************************************************************************)
(* Calculate the sum of the elements in set.                             *)
(*                                                                       *)
(* Example:                                                              *)
(*         SumSet(0 .. 10) = 55                                          *)
(*************************************************************************)
SumSet(set) ==
   FoldSet(+, 0, set)

(*************************************************************************)
(* Calculuate the product of the elements in set.                        *)
(*                                                                       *)
(* Example:                                                              *)
(*         ProductSet(1 .. 3) = 6                                        *)
(*************************************************************************)
ProductSet(set) ==
   FoldSet(LAMBDA x, y: x * y, 1, set)

(*************************************************************************)
(* An alias for FoldSet. ReduceSet was used instead of FoldSet in        *)
(* earlier versions of the community modules.                            *)
(*************************************************************************)
ReduceSet(op(_, _), set, acc) == 
   FoldSet(op, acc, set)

(*************************************************************************)
(* Calculate the sum of projections of the elements in a set.            *)
(*                                                                       *)
(* Example:                                                              *)
(*         MapThenSumSet(                                                *)
(*             LAMBDA e : e.n,                                           *)
(*             {[n |-> 0], [n |-> 1], [n |-> 2]}                         *)
(*         ) = 3                                                         *)
(*************************************************************************)
MapThenSumSet(op(_), set) ==
   MapThenFoldSet(+, 0, op, LAMBDA s : CHOOSE x \in s : TRUE, set)

(***************************************************************************)
(* Flattens a set of sets into a single set containing all elements.       *)
(*                                                                         *)
(* This is equivalent to TLA+ UNION operator.                              *)
(*                                                                         *)
(* NOTE: Use UNION directly instead of this operator. FlattenSet is only   *)
(* kept for backward compatibility.                                        *)
(*                                                                         *)
(* Example:                                                                *)
(*   FlattenSet({{1,2}, {2,3}, {4}}) = {1,2,3,4}                           *)
(*   FlattenSet({}) = {}                                                   *)
(*   FlattenSet({{}}) = {}                                                 *)
(***************************************************************************)
FlattenSet(S) ==
   UNION S

(***************************************************************************)
(* The symmetric difference of two sets.                                   *)
(*                                                                         *)
(* The symmetric difference of sets A and B contains elements that are     *)
(* in exactly one of A or B, but not in both. This is equivalent to        *)
(* (A ∪ B) \ (A ∩ B).                                                      *)
(*                                                                         *)
(* Examples:                                                               *)
(*   SymDiff({1,2,3}, {2,3,4}) = {1,4}                                     *)
(*   SymDiff({1,2}, {3,4}) = {1,2,3,4}                                     *)
(*   SymDiff({1,2}, {1,2}) = {}                                            *)
(***************************************************************************)
SymDiff(A, B) == (A \ B) \cup (B \ A)

-----------------------------------------------------------------------------

(*************************************************************************)
(* Quantify the elements in S matching the predicate (LAMDBA) P.         *)
(*                                                                       *)
(* This operator is overridden by FiniteSetsExt#quantify whose           *)
(* implementation does *not* enumerate the intermediate set! This is     *)
(* the only advantage that Quantify(...) has over Cardinality(...).      *)
(*                                                                       *)
(* Example:                                                              *)
(*          Quantify(1..9, LAMBDA n : n % 2 = 0) = 4                     *)
(*************************************************************************)
Quantify(S, P(_)) ==
   Cardinality({s \in S : P(s)})

-----------------------------------------------------------------------------

(*************************************************************************)
(* A k-subset ks of a set S has Cardinality(ks) = k.  The number of      *)
(* k-subsets of a set S with Cardinality(S) = n is given by the binomial *)
(* coefficients n over k.  A set S with Cardinality(S) = n has 2^n       *)
(* k-subsets.  \A k \notin 0..Cardinality(S): kSubset(k, S) = {}.        *)
(*                                                                       *)
(* This operator is overridden by FiniteSetsExt#kSubset whose            *)
(* implementation, contrary to  { s \in SUBSET S : Cardinality(s) = k }, *)
(* only enumerates the k-subsets of S and not all subsets.               *)
(*                                                                       *)
(* Example:                                                              *)
(*          kSubset(2, 1..3) = {{1,2},{2,3},{3,1}}                       *)
(*************************************************************************)
kSubset(k, S) == 
   { s \in SUBSET S : Cardinality(s) = k }

-----------------------------------------------------------------------------

(***************************************************************************)
(* We define Max(S) and Min(S) to be the maximum and minimum,              *)
(* respectively, of a finite, non-empty set S of integers.                 *)
(***************************************************************************)
Max(S) == CHOOSE x \in S : \A y \in S : x >= y
Min(S) == CHOOSE x \in S : \A y \in S : x =< y

-----------------------------------------------------------------------------

(***************************************************************************)
(* Compute all possible choice sets from a collection of sets.             *)
(*                                                                         *)
(* Given a collection of sets, this operator equals all possible sets      *)
(* that can be formed by choosing exactly one element from each input set. *)
(* This is related to the Cartesian product.                               *)
(*                                                                         *)
(* The implementation uses choice functions: functions that map each       *)
(* input set to one of its elements. The range of each such function       *)
(* gives us one possible choice set.                                       *)
(*                                                                         *)
(* Examples:                                                               *)
(*   Choices({{1,2}, {3}}) = {{1,3}, {2,3}}                                *)
(*   Choices({{1,2}, {2,3}, {5}}) =                                        *)
(*     {{1,2,5}, {1,3,5}, {2,3,5}, {2,5}}                                  *)
(*     (Note: {2,5} appears because we choose 2 from both sets)            *)
(*   Choices({}) = {{}}  (empty choice from empty collection)              *)
(***************************************************************************)
Choices(Sets) == LET ChoiceFunction(Ts) == { f \in [Ts -> UNION Ts] : 
                                               \A T \in Ts : f[T] \in T }
                 IN  { Range(f) : f \in ChoiceFunction(Sets) }

-----------------------------------------------------------------------------

(***************************************************************************)
(* Chooses unique element from the input set matching the predicate        *)
(* (LAMDBA) P.                                                             *)
(*                                                                         *)
(* Contrary to CHOOSE, fails with                                          *)
(*      "CHOOSE x \\in S: P, but no element of S satisfied P:              *)
(* not just if P(_) holds for none of the elements in S, but also if       *)
(* P(_) holds for more than one element in S.                              *)
(*                                                                         *)
(* Example:                                                                *)
(*          ChooseUnique({2, 3, 4, 5}, LAMBDA x : x % 3 = 1) = 4           *)
(*                                                                         *)
(***************************************************************************)
ChooseUnique(S, P(_)) == CHOOSE x \in S :
                              P(x) /\ \A y \in S : P(y) => y = x

=============================================================================
"""#,
  "Folds": #"""
------------------------------- MODULE Folds -------------------------------
(***************************************************************************)
(* This module provides a general framework for folding operations over    *)
(* sets with flexible element selection and transformation.                *)
(*                                                                         *)
(* The main operator MapThenFoldSet is the foundation for many other       *)
(* folding operations found in:                                            *)
(*   - FiniteSetsExt.FoldSet (simplified for sets)                         *)
(*   - Functions.FoldFunction (specialized for functions)                  *)
(*   - SequencesExt.FoldSeq (specialized for sequences)                    *)
(*                                                                         *)
(***************************************************************************)

MapThenFoldSet(op(_,_), base, f(_), choose(_), S) ==
(******************************************************************************)
(* Starting from base, apply op to f(x), for all x \in S, by choosing the set *)
(* elements with `choose`. If there are multiple ways for choosing an element,*)
(* op should be associative and commutative. Otherwise, the result may depend *)
(* on the concrete implementation of `choose`.                                *)
(*                                                                            *)
(* FoldSet, a simpler version for sets is contained in FiniteSetsEx.          *)
(* FoldFunction, a simpler version for functions is contained in Functions.   *)
(* FoldSequence, a simpler version for sequences is contained in SequencesExt.*)
(*                                                                            *)
(* Example:                                                                   *)
(*                                                                            *)
(*  MapThenFoldSet(LAMBDA x,y: x \cup y,                                      *)
(*                 {},                                                        *)
(*                 LAMBDA x: {{x}},                                           *)
(*                 LAMBDA set: CHOOSE x \in set: TRUE,                        *)
(*                 {1,2})                                                     *)
(*       = {{1},{2}}                                                          *)
(******************************************************************************)
  LET iter[s \in SUBSET S] ==
        IF s = {} THEN base
        ELSE LET x == choose(s)
             IN  op(f(x), iter[s \ {x}])
  IN  iter[S]


=============================================================================
"""#,
  "Functions": #"""
------------------------------ MODULE Functions -----------------------------
(***************************************************************************)
(* `^{\large\bf \vspace{12pt}                                              *)
(*  Notions about functions including injection, surjection, and bijection.*)
(*  Originally contributed by Tom Rodeheffer, MSR.                         *)
(*  \vspace{12pt}}^'                                                       *)
(***************************************************************************)

EXTENDS Integers, Folds

(***************************************************************************)
(* Restriction of a function to a set (should be a subset of the domain).  *)
(***************************************************************************)
Restrict(f,S) == [ x \in S |-> f[x] ]

(***************************************************************************)
(* Restriction of a function to the subset of its domain satisfying a      *)
(* test predicate.                                                         *)
(*                                                                         *)
(* Example:                                                                *)
(*   (LET f == (0 :> "a" @@ 1 :> "b" @@ 2 :> "c")                          *)
(*    IN  RestrictDomain(f, LAMBDA x : x \in {0,2}))                       *)
(*   = (0 :> "a" @@ 2 :> "c")                                              *)
(***************************************************************************)
RestrictDomain(f, Test(_)) == Restrict(f, {x \in DOMAIN f : Test(x)})

(***************************************************************************)
(* Restriction of a function to the subset of its domain for which the     *)
(* function values satisfy a test predicate.                               *)
(*                                                                         *)
(* Example:                                                                *)
(*   (LET f == ("a" :> 0 @@ "b" :> 1 @@ "c" :> 2)                          *)
(*    IN  RestrictValues(f, LAMBDA y : y \in {0,2}))                       *)
(*   = ("a" :> 0 @@ "b" :> 2)                                              *)
(*                                                                         *)
(* This is similar to the operator SelectSeq from the standard Sequences   *)
(* module and related to standard "filter" functions in functional         *)
(* programming. However, SelectSeq produces sequences, whereas             *)
(* RestrictValues will in general not. For example,                        *)
(*                                                                         *)
(*   RestrictValues([0,1,2], LAMBDA y : y \in {0,2})                       *)
(*   = (1 :> 0 @@ 3 :> 2)                                                  *)
(***************************************************************************)
RestrictValues(f, Test(_)) ==
  LET S == {x \in DOMAIN f : Test(f[x])}
  IN  Restrict(f, S)

(***************************************************************************)
(* Check if a function narrow is a restriction of a function wide, i.e.    *)
(* Is the domain of narrow a subset of that of wide, and does the          *)
(* projection of wide on the domain of narrow have the same image as       *)
(* narrow does.                                                            *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsRestriction([one |-> 1], [one |-> 1, two |-> 2])                    *)
(*   IsRestriction([one |-> 1], [one |-> 1])                               *)
(*  ~IsRestriction([one |-> 1, two |-> 2], [one |-> 1, two |-> 3])         *)
(*  ~IsRestriction([one |-> 1], [2 |-> two])                               *)
(*  ~IsRestriction([one |-> 1, two |-> 2], [two |-> 2])                    *)
(***************************************************************************)
IsRestriction(narrow, wide) ==
    /\ DOMAIN narrow \subseteq DOMAIN wide 
    /\ \A x \in DOMAIN narrow \intersect DOMAIN wide: narrow[x] = wide[x]

(***************************************************************************)
(* Range of a function.                                                    *)
(* Note: The image of a set under function f can be defined as             *)
(*       Range(Restrict(f,S)).                                             *)
(***************************************************************************)
Range(f) == { f[x] : x \in DOMAIN f }

(***************************************************************************)
(* Assuming DOMAIN f \subseteq DOMAIN g, apply the binary operation T to   *)
(* the corresponding elements of the two functions f and g.                *)
(*                                                                         *)
(* Example:                                                                *)
(*   LET f == ("a" :> 0 @@ "b" :> 1 @@ "c" :> 2)                           *)
(*       g == ("a" :> 1 @@ "b" :> 1 @@ "c" :> 3)                           *)
(*   IN Pointwise(f,g,+) = ("a" :> 1 @@ "b" :> 2 @@ "c" :> 5 )             *)
(***************************************************************************)
Pointwise(f, g, T(_,_)) == [ e \in DOMAIN f |-> T(f[e], g[e]) ]

(***************************************************************************)
(* The inverse of a function.                                              *)
(* Example:                                                                *)
(*    LET f == ("a" :> 0 @@ "b" :> 1 @@ "c" :> 2)                          *)
(*    IN Inverse(f, DOMAIN f, Range(f)) =                                  *)
(*                                 (0 :> "a" @@ 1 :> "b" @@ 2 :> "c")      *)
(* Example:                                                                *)
(*    LET f == ("a" :> 0 @@ "b" :> 1 @@ "c" :> 2)                          *)
(*    IN Inverse(f, DOMAIN f, {1,3}) =                                     *)
(*                                 1 :> "b" @@ 3 :> "a")                   *)
(***************************************************************************)
Inverse(f,S,T) == [t \in T |-> CHOOSE s \in S : t \in Range(f) => f[s] = t]

(***************************************************************************)
(* The inverse of a function.                                              *)
(***************************************************************************)
AntiFunction(f) == Inverse(f, DOMAIN f, Range(f))

(***************************************************************************)
(* A function is injective iff it maps each element in its domain to a     *)
(* distinct element.                                                       *)
(*                                                                         *)
(* This definition is overridden by TLC in the Java class Functions.java   *)
(* The operator is overridden by the Java method with the same name.       *)
(***************************************************************************)
IsInjective(f) == \A a,b \in DOMAIN f : f[a] = f[b] => a = b

(***************************************************************************)
(* Set of injections between two sets.                                     *)
(***************************************************************************)
Injection(S,T) == { M \in [S -> T] : IsInjective(M) }


(***************************************************************************)
(* A map is a surjection iff for each element in the range there is some   *)
(* element in the domain that maps to it.                                  *)
(***************************************************************************)
Surjection(S,T) == { M \in [S -> T] : \A t \in T : \E s \in S : M[s] = t }


(***************************************************************************)
(* A map is a bijection iff it is both an injection and a surjection.      *)
(***************************************************************************)
Bijection(S,T) == Injection(S,T) \cap Surjection(S,T)


(***************************************************************************)
(* An injection, surjection, or bijection exists if the corresponding set  *)
(* is nonempty.                                                            *)
(***************************************************************************)
ExistsInjection(S,T)  == Injection(S,T) # {}
ExistsSurjection(S,T) == Surjection(S,T) # {}
ExistsBijection(S,T)  == Bijection(S,T) # {}

--------------------------------------------------------------------------------

(***************************************************************************)
(* Applies the binary operator op on the elements f[i] for i \in indices,  *)
(* a subset of DOMAIN f, in an unspecified order, starting from value      *)
(* base. The result is                                                     *)
(*    op(f[i],op(f[j], ..., op(f[k],base) ...))                            *)
(* where i,j,k range over the sets indices.                                *)
(*                                                                         *)
(* op should be associative and commutative, because we can not assume a   *)
(* particular ordering of i, j, and k                                      *)
(*                                                                         *)
(* Example:                                                                *)
(*  FoldFunctionOnSet(LAMBDA x,y: {x} \cup y, {}, <<1,2>>, {}) = {}        *)
(***************************************************************************)
FoldFunctionOnSet(op(_,_), base, fun, indices) ==
  MapThenFoldSet(op, base, LAMBDA i : fun[i], LAMBDA s: CHOOSE x \in s : TRUE, indices)

(***************************************************************************)
(* Special case of the above where indices = DOMAIN fun. In other words,   *)
(* the values f[i] for all i \in DOMAIN fun, are combined using the binary *)
(* operator op, in an unspecified order.                                   *)
(*                                                                         *)
(* Example:                                                                *)
(*  FoldFunction(LAMBDA x,y: {x} \cup y, {}, <<1,2,1>>) = {1,2}            *)
(***************************************************************************)
FoldFunction(op(_,_), base, fun) ==
  FoldFunctionOnSet(op, base, fun, DOMAIN fun)

(***************************************************************************)
(* Sum the values f[i] for i \in indices, a subset of DOMAIN f.            *)
(*                                                                         *)
(* Example:                                                                *)
(*  SumFunctionOnSet(<<4,5,6>>, {1,2}) = 9                                 *)
(*  SumFunction(<<4,5,6>>) = 15                                            *)
(***************************************************************************)
SumFunctionOnSet(fun, indices) == FoldFunctionOnSet(+, 0, fun, indices)
SumFunction(fun) == SumFunctionOnSet(fun, DOMAIN fun)

=============================================================================
\* Created Thu Apr 11 10:30:48 PDT 2013 by tomr
"""#,
  "GraphViz": #"""
---------------------------- MODULE GraphViz -------------------------------

DotDiGraph(G, VL(_), EL(_)) ==
	TRUE

===============================================================================
"""#,
  "Graphs": #"""
------------------------------- MODULE Graphs --------------------------------
(****************************************************************************)
(* Representation of (directed) graphs in TLA+.                             *)
(* A graph is represented as a record with two fields:                      *)
(* - node holds the set of nodes of the graph,                              *)
(* - edge holds the set of edges, represented as pairs of nodes.            *)
(* The definitions of the operators SimplePath, AreConnectedIn, and         *)
(* IsStronglyConnected are overridden by TLC with methods defined in        *)
(* tlc2/overrides/Graphs.java.                                              *)
(****************************************************************************)

EXTENDS Naturals, Sequences, FiniteSets, SequencesExt, Relation

(* TLAPM does not play well with LOCAL INSTANCE. 
   Reinstate the following when that issue is fixed.
LOCAL INSTANCE Naturals
LOCAL INSTANCE Sequences
LOCAL INSTANCE FiniteSets
LOCAL INSTANCE SequencesExt
LOCAL INSTANCE Relation
*)

(***************************************************************************)
IsDirectedGraph(G) ==
   /\ G = [node |-> G.node, edge |-> G.edge]
   /\ G.edge \subseteq (G.node \X G.node)

DirectedSubgraph(G) ==    
  {H \in [node : SUBSET G.node, edge : SUBSET (G.node \X G.node)] :
     IsDirectedGraph(H) /\ H.edge \subseteq G.edge}

Transpose(G) ==
    \* https://en.wikipedia.org/wiki/Transpose_graph
    [ edge |-> { <<e[2], e[1]>> : e \in G.edge }, 
      node |-> G.node] 

-----------------------------------------------------------------------------
(***************************************************************************)
(* An undirected graph can be represented as a directed graph with a       *)
(* symmetric edge relation. However, see alternative definitions of        *)
(* undirected graphs in module UndirectedGraphs.                           *)
(***************************************************************************)
IsUndirectedGraph(G) ==
   /\ IsDirectedGraph(G)
   /\ \A e \in G.edge : <<e[2], e[1]>> \in G.edge

UndirectedSubgraph(G) == {H \in DirectedSubgraph(G) : IsUndirectedGraph(H)}
-----------------------------------------------------------------------------
(***************************************************************************)
(* A path in a graph is a non-empty sequence of nodes connected by edges.  *)
(* A simple path is a path that does not contain duplicate nodes.          *)
(* Two nodes m and n are connected if there exists a path from m to n.     *)
(* A graph is strongly connected if all of its nodes are connected.        *)
(***************************************************************************)
Path(G) == {p \in Seq(G.node) :
             /\ p # << >>
             /\ \A i \in 1..(Len(p)-1) : <<p[i], p[i+1]>> \in G.edge}

SimplePath(G) ==
    { p \in Path(G) : \A i,j \in 1..Len(p) : p[i] = p[j] => i = j }

AreConnectedIn(m, n, G) == 
  \E p \in Path(G) : (p[1] = m) /\ (p[Len(p)] = n)

IsStronglyConnected(G) == 
  \* A graph is strongly connected if all pairs of nodes are connected.
  \A m, n \in G.node : AreConnectedIn(m, n, G) 

ConnectionsIn(G) ==
  \* Compute a Boolean matrix that indicates, for each pair of nodes,
  \* if there exists a path that links the two nodes. The computation,
  \* based on Warshall's algorithm, is much more efficient than the
  \* definition used in AreConnectedIn, and the result can be cached
  \* by TLC, avoiding recomputation.
  \* Note that this is well-defined only for finite graphs.
  LET C[N \in SUBSET G.node] ==
      \* Matrix representing the existence of paths whose inner nodes
      \* (i.e., except for the source and the target) are all in the
      \* set of nodes N.
      IF N = {}
      THEN [m,n \in G.node |-> m = n \/ <<m,n>> \in G.edge]
      ELSE LET u == CHOOSE u \in N : TRUE
               Cu == C[N \ {u}]
           IN  [m,n \in G.node |-> \/ Cu[m,n]
                                   \/ Cu[m,u] /\ Cu[u,n]]
  IN  C[G.node]

-----------------------------------------------------------------------------
(***************************************************************************)
(* A tree is a directed graph (with edges pointing towards the root)       *)
(* such that:                                                              *)
(* - the root is a node of the graph (in particular, a tree is non-empty), *)
(* - every node has a single parent, and                                   *)
(* - every node is connected to the root.                                  *)
(*                                                                         *)
(* Note that a tree with edges pointing towards the leaves satisfies       *)
(* IsTreeWithRoot(Transpose(G), r).                                        *)
(***************************************************************************)
IsTreeWithRoot(G, r) ==
  /\ IsDirectedGraph(G)
  /\ r \in G.node
  /\ \A e \in G.edge : /\ e[1] # r
                       /\ \A f \in G.edge : (e[1] = f[1]) => (e = f)
  /\ \A n \in G.node : AreConnectedIn(n, r, G)

-----------------------------------------------------------------------------
(*************************************************************)
(* Returns the union of two graphs.                          *)
(*                                                           *)
(* Example:                                                  *)
(*   G = [node |-> {1, 2}, edge |-> {<<1, 2>>}]              *)
(*   H = [node |-> {2, 3}, edge |-> {<<2, 3>>}]              *)
(*   GraphUnion(G, H)                                        *)
(*     = [node |-> {1, 2, 3}, edge |-> {<<1, 2>>, <<2, 3>>}] *)
(*************************************************************)
GraphUnion(G, H) ==
    [node |-> G.node \union H.node, edge |-> G.edge \union H.edge]

(********************************************************************)
(* Checks whether the graph G is bipartite with partitions U and V. *)
(*                                                                  *)
(* Example:                                                         *)
(*   G = [node |-> {1, 2, 3, 4},                                    *)
(*        edge |-> {<<1, 2>>, <<2, 3>>, <<3, 4>>}]                  *)
(*   IsBipartiteWithPartitions(G, {1, 3}, {2, 4}) = TRUE            *)
(********************************************************************)
IsBipartiteWithPartitions(G, U, V) ==
    /\ U \cap V = {}
    /\ G.node \subseteq (U \cup V)
    /\ \A e \in G.edge: \/ e[1] \in U /\ e[2] \in V
                        \/ e[2] \in U /\ e[1] \in V

(**************************************************************************)
(* Checks whether the graph G contains a cycle.                           *)
(*                                                                        *)
(* Note: Relies on the definition of ConnectionsIn. Please note that this *)
(* operator is defined recursively.                                       *)
(**************************************************************************)
HasCycle(G) ==
    \/ \E n \in G.node: << n, n >> \in G.edge
    \/ \E m, n \in G.node:
        /\ m # n
        /\ ConnectionsIn(G)[m, n]
        /\ ConnectionsIn(G)[n, m]

(**************************************************************************)
(* Checks whether the directed graph G is a directed Acyclic Graph (DAG). *)
(**************************************************************************)
IsDag(G) ==
    /\ IsDirectedGraph(G)
    /\ ~HasCycle(G)

(**************************************************************************)
(* Returns the set of nodes that are immediate successors of node n in G. *)
(*                                                                        *)
(* Example:                                                               *)
(*   G = [node |-> {1, 2, 3}, edge |-> {<<1, 2>>, <<1, 3>>}]              *)
(*   Successors(G, 1) = {2, 3}                                            *)
(**************************************************************************)
Successors(G, n) == {m \in G.node: << n, m >> \in G.edge}

(****************************************************************************)
(* Returns the set of nodes that are immediate successors of any node in S. *)
(*                                                                          *)
(* Example:                                                                 *)
(*   G = [node |-> {1, 2, 3}, edge |-> {<<1, 2>>, <<1, 3>>}]                *)
(*   AllSuccessors(G, {1, 2}) = {2, 3}                                      *)
(****************************************************************************)
AllSuccessors(G, S) == UNION {Successors(G, n): n \in S}

(****************************************************************************)
(* Returns the set of nodes that are immediate predecessors of node n in G. *)
(*                                                                          *)
(* Example:                                                                 *)
(*   G = [node |-> {1, 2, 3}, edge |-> {<<2, 1>>, <<3, 1>>}]                *)
(*   Predecessors(G, 1) = {2, 3}                                            *)
(****************************************************************************)
Predecessors(G, n) == {m \in G.node: << m, n >> \in G.edge}

(******************************************************************************)
(* Returns the set of nodes that are immediate predecessors of any node in S. *)
(*                                                                            *)
(* Example:                                                                   *)
(*   G = [node |-> {1, 2, 3}, edge |-> {<<2, 1>>, <<3, 1>>}]                  *)
(*   AllPredecessors(G, {1, 2}) = {2, 3}                                      *)
(******************************************************************************)
AllPredecessors(G, S) == UNION {Predecessors(G, n): n \in S}

(***************************************************************************)
(* Returns the set of all nodes in graph G that have a path to node n.     *)
(*                                                                         *)
(* Example:                                                                *)
(*   G == [node |-> {1, 2, 3, 4}, edge |-> {<<4, 2>>, <<2, 1>>, <<3, 1>>}] *)
(*   Ancestors(G, 1) = {2, 3, 4}                                           *)
(***************************************************************************)
Ancestors(G, n) ==
  LET EdgeRelation ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*        [<<x, y>> \in G.node \X G.node |-> <<x, y>> \in G.edge]
        [p \in G.node \X G.node |-> <<p[1], p[2]>> \in G.edge]
  IN  { m \in G.node : TransitiveClosure(EdgeRelation, G.node)[m, n] }

(***************************************************************************)
(* Returns the set of all nodes in graph G that are reachable from node n *)
(*                                                                         *)
(* Example:                                                                *)
(*   G == [node |-> {1, 2, 3, 4}, edge |-> {<<4, 2>>, <<2, 1>>, <<3, 1>>}] *)
(*   Descendants(G, 4) = {1, 2}                                            *)
(***************************************************************************)
Descendants(G, n) ==
  LET EdgeRelation ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*        [<<x, y>> \in G.node \X G.node |-> <<x, y>> \in G.edge]
        [p \in G.node \X G.node |-> <<p[1], p[2]>> \in G.edge]
  IN  { m \in G.node : TransitiveClosure(EdgeRelation, G.node)[n, m] }

(*************************************************************)
(* Returns the in-degree of node n in directed graph G.      *)
(*                                                           *)
(* Example:                                                  *)
(*   G = [node |-> {1, 2, 3}, edge |-> {<<2, 1>>, <<3, 1>>}] *)
(*   InDegree(G, 1) = 2                                      *)
(*************************************************************)
InDegree(G, n) == Cardinality(Predecessors(G, n))

(*************************************************************)
(* Returns the out-degree of node n in directed graph G.     *)
(*                                                           *)
(* Example:                                                  *)
(*   G = [node |-> {1, 2, 3}, edge |-> {<<1, 2>>, <<1, 3>>}] *)
(*   OutDegree(G, 1) = 2                                     *)
(*************************************************************)
OutDegree(G, n) == Cardinality(Successors(G, n))

(***************************************)
(* Returns the set of root nodes of G. *)
(***************************************)
Roots(G) == {n \in G.node: Predecessors(G, n) = {}}

(***************************************)
(* Returns the set of leaf nodes of G. *)
(***************************************)
Leaves(G) == {n \in G.node: Successors(G, n) = {}}
-----------------------------------------------------------------------------
(*****************************************)
(* The graph with no nodes and no edges. *)
(*****************************************)
EmptyGraph == [node |-> {}, edge |-> {}]

(************************************************************************)
(* The set of all possible labeled directed graphs whose node set is S. *)
(*                                                                      *)
(* Example:                                                             *)
(*   Graphs({1, 2}) = {                                                 *)
(*     [node |-> {1, 2}, edge |-> {}],                                  *)
(*     [node |-> {1, 2}, edge |-> {<<1, 2>>}],                          *)
(*     [node |-> {1, 2}, edge |-> {<<1, 2>>, <<2, 1>>}],                *)
(*     ...                                                              *)
(*   }                                                                  *)
(************************************************************************)
Graphs(S) == [node: {S}, edge: SUBSET (S \X S)]
=============================================================================
"""#,
  "IOUtils": #"""
------------------------------ MODULE IOUtils ------------------------------
(***************************************************************************)
(* This module provides operators for input/output operations and          *)
(* external process execution. All operators are overridden by Java        *)
(* implementations that perform the actual I/O operations.                 *)
(*                                                                         *)
(* The module enables TLA+ specifications to:                              *)
(*   - Execute external commands and capture their output                  *)
(*   - Serialize/deserialize TLA+ values to/from files                     *)
(*   - Access environment variables                                        *)
(*   - Interface with external systems during model checking               *)
(*                                                                         *)
(* Note: Some operators in this module evaluate to TRUE in TLA+ but        *)
(* perform side effects when executed by TLC with the Java overrides.      *)
(***************************************************************************)

LOCAL INSTANCE TLC
LOCAL INSTANCE Integers
LOCAL INSTANCE Sequences
LOCAL INSTANCE SequencesExt
  (*************************************************************************)
  (* Imports the definitions from the modules, but doesn't export them.    *)
  (*************************************************************************)

(***************************************************************************)
(* Serializes the given value to the file in Java's object serialization   *)
(* format.                                                                 *)
(*                                                                         *)
(* Parameters:                                                             *)
(*   - val: The TLA+ value to serialize                                    *)
(*   - absoluteFilename: Absolute path to the output file                  *)
(*   - compress: Boolean indicating whether to compress the output         *)
(***************************************************************************)
IOSerialize(val, absoluteFilename, compress) == TRUE

(***************************************************************************)
(* Deserializes a TLA+ value from a file in Java's object serialization    *)
(* format.                                                                 *)
(*                                                                         *)
(* Parameters:                                                             *)
(*   - absoluteFilename: Absolute path to the input file                   *)
(*   - compressed: Boolean indicating whether the file is compressed       *)
(*                                                                         *)
(* Returns the deserialized TLA+ value.                                    *)
(***************************************************************************)
IODeserialize(absoluteFilename, compressed) == CHOOSE val : TRUE

(*******************************************************************************)
(* value: TLA+ value to be serialized.                                         *)
(* dest: Destination to serialize to such as a file or URL.                    *)
(* options: Record of serializer-specific options with format mandatory to     *)
(* identify a serializer.  Read a seriazlier's documentation for serializer-   *)
(* specific options.                                                           *)
(*******************************************************************************)
Serialize(value, dest, options) ==
  CHOOSE r \in [exitValue : Int, stdout : STRING, stderr : STRING] : TRUE

(*******************************************************************************)
(* src: Destination to serialize to such as a file or URL.                     *)
(* options: Record of serializer-specific options with format mandatory to     *)
(* identify a serializer.  Read a seriazlier's documentation for serializer-   *)
(* specific options.                                                           *)
(*******************************************************************************)
Deserialize(src, options) ==
  CHOOSE val : TRUE

----------------------------------------------------------------------------

(*******************************************************************************)
(* Spawns the given command as a sub-process of TLC.  The sequence of sequence *)
(* of strings `command' signifies the external program file to be invoked and  *)
(* its arguments:                                                              *)
(*     IOExec(<<"ls", "-lah", "/tmp">>)                                        *)
(*     IOExec(<<"bash", "-c", "echo \"Col1#Col2\" > /tmp/out.csv">>            *)
(* see https://docs.oracle.com/javase/7/docs/api/java/lang/ProcessBuilder.html *)
(*******************************************************************************)
IOExec(command) ==
  CHOOSE r \in [exitValue : Int, stdout : STRING, stderr : STRING] : TRUE

(*******************************************************************************)
(* See IOExec                                                                  *)
(*     LET ENV = {<<"Var1", "SomeVal">>, <<"Var2", 42>>}                       *)
(*     IN IOEnvExec(ENV, <<"ls", "-lah", "/tmp">>)                             *)
(*******************************************************************************)
IOEnvExec(env, command) ==
  CHOOSE r \in [exitValue : Int, stdout : STRING, stderr : STRING] : TRUE

(*************************************************************************)
(* Spawns the given printf-style command as a sub-process of TLC.  The   *)
(* n-th flag in `commandTemplate' is substituted with the n-th element   *)
(* of the sequence `parameters':                                         *)
(*     IOExecTemplate(<<"ls", "%s" "%s">>, <<"-lah", "/tmp">>)           *)
(*     IOExecTemplate(<<"ls %1$s %2$s">>, <<"-lah", "/tmp">>)            *)
(* see http://docs.oracle.com/javase/7/docs/api/java/util/Formatter.html *)
(*************************************************************************)
IOExecTemplate(commandTemplate, parameters) ==
  CHOOSE r \in [exitValue : Int, stdout : STRING, stderr : STRING] : TRUE

(*******************************************************************************)
(* See IOExecTemplate                                                          *)
(*     LET ENV = {<<"Var1", "SomeVal">>, <<"Var2", 42>>}                       *)
(*     IN IOEnvExecTemplate(ENV, <<"ls", "-lah", "/tmp">>)                     *)
(*******************************************************************************)
IOEnvExecTemplate(env, commandTemplate, parameters) ==
  CHOOSE r \in [exitValue : Int, stdout : STRING, stderr : STRING] : TRUE

(*************************************************************************)
(* The process' environment variables.                                   *)
(*************************************************************************)
IOEnv ==
  CHOOSE r \in [STRING -> STRING] : TRUE

(***************************************************************************)
(* Converts a string representation of a number to a number.               *)
(*                                                                         *)
(* This is useful for processing environment variables or command output   *)
(* that contains numeric values as strings.                                *)
(*                                                                         *)
(* Examples:                                                               *)
(*   atoi("42") = 42                                                       *)
(*   atoi("-17") = -17                                                     *)
(*   atoi("0") = 0                                                         *)
(*                                                                         *)
(* Usage with environment variables:                                       *)
(*   Assuming environment variable PORT is set to "8080":                  *)
(*   atoi(IOEnv.PORT) = 8080                                               *)
(***************************************************************************)
atoi(str) ==
  CHOOSE i \in Int : ToString(i) = str

(***************************************************************************)
(* Pads a natural number with leading zeros to achieve a specified width.  *)
(*                                                                         *)
(* This function converts a natural number to a string and pads it with    *)
(* leading zeros if necessary to reach the specified width. If the         *)
(* number's string representation is already equal to or longer than the   *)
(* specified width, no padding is added.                                   *)
(*                                                                         *)
(* Parameters:                                                             *)
(*   - n: The natural number to be padded (must be >= 0)                   *)
(*   - width: The desired total width of the resulting string              *)
(*                                                                         *)
(* Examples:                                                               *)
(*   zeroPadN(42, 5) = "00042"                                             *)
(*   zeroPadN(123, 3) = "123"                                              *)
(*   zeroPadN(7, 1) = "7"                                                  *)
(*   zeroPadN(0, 4) = "0000"                                               *)
(*                                                                         *)
(* Note: Negative numbers are not supported and may produce unexpected     *)
(* results.                                                                *)
(*                                                                         *)
(* Returns a sequence of characters representing the zero-padded number.   *)
(***************************************************************************)
zeroPadN(n, width) ==
    LET s == ToString(n)
        padLen == width - Len(s)
        zeros == [i \in 1..padLen |-> "0"]
    IN FoldLeft(LAMBDA acc, z: acc \o z, "", zeros) \o s
============================================================================
"""#,
  "Integers": #"""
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
"""#,
  "Json": #"""
-------------------------------- MODULE Json --------------------------------

LOCAL INSTANCE Sequences
LOCAL INSTANCE FiniteSets
LOCAL INSTANCE TLC
  (*************************************************************************)
  (* Imports the definitions from the modules, but doesn't export them.    *)
  (*************************************************************************)

-----------------------------------------------------------------------------

LOCAL IsSequence(F, D) == TRUE \/ FALSE

LOCAL ToJsonKeyValue(F, d) ==
  ToString(ToString(d)) \o ":" \o ToString(F[d])

RECURSIVE ToJsonObjectString(_,_)
LOCAL ToJsonObjectString(F, D) == \* LOCAL just a hint for humans.
  LET d == CHOOSE d \in D: TRUE
  IN IF D = DOMAIN F
     THEN "{" \o ToJsonKeyValue(F, d) \o IF D \ {d} = {}
                                         THEN "}"
                                         ELSE ToJsonObjectString(F, D \ {d})
     ELSE ", " \o ToJsonKeyValue(F, d) \o IF D \ {d} = {}
                                          THEN "}"
                                          ELSE ToJsonObjectString(F, D \ {d})

RECURSIVE ToJsonArrayString(_,_)
LOCAL ToJsonArrayString(F, D) == \* LOCAL just a hint for humans.
  LET d == CHOOSE d \in D: TRUE
  IN IF D = DOMAIN F
     THEN "[" \o ToString(F[d]) \o IF D \ {d} = {}
                                   THEN "]"
                                   ELSE ToJsonArrayString(F, D \ {d})
     ELSE ", " \o ToString(F[d]) \o IF D \ {d} = {}
                                    THEN "]"
                                    ELSE ToJsonArrayString(F, D \ {d})

RECURSIVE ToJsonString(_,_)
LOCAL ToJsonString(F, D) == \* LOCAL just a hint for humans.
  IF IsFiniteSet(F) \/ IsSequence(F, D) THEN
    ToJsonArrayString(F, D)
  ELSE
    ToJsonObjectString(F, D)

ToJson(value) ==
  (*************************************************************************)
  (* Converts the given value to a JSON string. Records are converted to   *)
  (* JSON objects, tuples to JSON arrays, and scalar values as their JSON  *)
  (* representation.                                                       *)
  (*************************************************************************)
  IF DOMAIN value = {} THEN
    "{}"
  ELSE
    ToJsonString(value, DOMAIN value)

ToJsonArray(value) ==
  (*************************************************************************)
  (* Converts the given tuple value to a JSON array.                       *)
  (*************************************************************************)
  IF DOMAIN value = {} THEN
    "[]"
  ELSE
    ToJsonArrayString(value, DOMAIN value)

ToJsonObject(value) ==
  (*************************************************************************)
  (* Converts the given tuple value to a JSON object.                      *)
  (*************************************************************************)
  IF DOMAIN value = {} THEN
    "{}"
  ELSE
    ToJsonObjectString(value, DOMAIN value)

JsonSerialize(absoluteFilename, value) ==
  (*************************************************************************)
  (* Serializes a tuple of values to the given file as (plain) JSON.       *)
  (* Records will be serialized as a JSON objects, and tuples as arrays.   *)
  (*************************************************************************)
  TRUE

JsonDeserialize(absoluteFilename) ==
  (*************************************************************************)
  (* Deserializes JSON values from the given file. JSON objects will be    *)
  (* deserialized to records, and arrays will be deserialized to tuples.   *)
  (*************************************************************************)
  CHOOSE val : TRUE

ndJsonSerialize(absoluteFilename, value) ==
  (*************************************************************************)
  (* Serializes a tuple of values to the given file as newline delimited   *)
  (* JSON. Records will be serialized as a JSON objects, and tuples as     *)
  (* arrays.                                                               *)
  (*************************************************************************)
  TRUE

ndJsonDeserialize(absoluteFilename) ==
  (*************************************************************************)
  (* Deserializes JSON values from the given file. JSON values must be     *)
  (* separated by newlines. JSON objects will be deserialized to records,  *)
  (* and arrays will be deserialized to tuples.                            *)
  (*************************************************************************)
  CHOOSE val : TRUE

=============================================================================
"""#,
  "Naturals": #"""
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
"""#,
  "Randomization": #"""
-------------------------- MODULE Randomization------------------------------
(***************************************************************************)
(* This module defines operators for choosing pseudo-random subsets of a   *)
(* set.  It is useful for inductive invariance checking, where the         *)
(* operators appear only in the initial predicate.  However, it may have   *)
(* other uses.                                                             *)
(*                                                                         *)
(* In breadth-first search model checking, the pseudo-random choices made  *)
(* when computing possible steps satisfying the next-state relation are    *)
(* determined by the first state of the step.  Thus, the choices made for  *)
(* a particular state will be the same in successive runs of TLC.  This is *)
(* done to permit TLC to generate an error trace if an error is found.     *)
(* This applies only when TLC is run in breadth-first search mode.  In     *)
(* particular, the choices made in simulation mode are independent of the  *)
(* state for which they are made.                                          *)
(***************************************************************************)

(***************************************************************************)
(* Except for TestRandomSetOfSubsets, all these definitions are overridden *)
(* by TLC in the Java class tlc2.module.Randomization.  Each operator is   *)
(* overridden by the Java method with the same name.                       *)
(***************************************************************************)
LOCAL INSTANCE Naturals
LOCAL INSTANCE FiniteSets

(***************************************************************************)
(* RandomSubset(k, S) equals a randomly chosen subset of S containing k    *)
(* elements, where 0 < k < Cardinality(S).                                 *)
(***************************************************************************)
RandomSubset(k, S) == CHOOSE T \in SUBSET S : Cardinality(T) = k

(***************************************************************************)
(* RandomSetOfSubsets(k, n, S) equals a pseudo-randomly chosen set of      *)
(* subsets of S -- that is, a randomly chosen subset of SUBSET S .  Thus,  *)
(* each element T of this set is a subset of S.  Each such T is chosen so  *)
(* that each element of S has a probability n / Cardinality(S) of being in *)
(* T.  Thus, the average number of elements in each chosen subset T is n.  *)
(* The set RandomSetOfSubsets(k, n, S) is obtained by making k such        *)
(* choices of T .  Because this can produce duplicate choices, the number  *)
(* of elements T in this set may be less than k.  The average number of    *)
(* elements in RandomSetOfSubsets(k, n, S) seems to be difficult to        *)
(* compute in general.  However, there is very little variation in the     *)
(* actual number of elements in the chosen set for fixed values of k, n,   *)
(* and Cardinality(S).  You can therefore use the operator                 *)
(* TestRandomSetOfSubsets defined below to find out approximately how      *)
(* close to k the cardinality of the chosen set of subsets is.             *)
(***************************************************************************)
RandomSetOfSubsets(k, n, S) == CHOOSE T \in SUBSET SUBSET S :
                                              Cardinality(T) \leq k

(***************************************************************************)
(* The value of TestRandomSetOfSubsets(k, n, S) is a sequence of five      *)
(* values that are the cardinality of the set of subsets produced by five  *)
(* executions of RandomSetOfSubsets(k, n, S).  For constant values of k,   *)
(* n, and S, you can enter TestRandomSetOfSubsets(k, n, S) in the Evaluate *)
(* Constant Expression section of a TLC model in the TLA+ Toolbox.         *)
(* Running TLC will then tell you the approximate number of elements in    *)
(* the set of subsets produced by RandomSetOfSubsets for these parameters. *)
(* You can then choose k to obtain a set of the desired size.              *)
(***************************************************************************)
TestRandomSetOfSubsets(k, n, S) ==
              [i \in 1..5 |-> Cardinality(RandomSetOfSubsets(k, n, S))]

=============================================================================
"""#,
  "RealTime": #"""
----------------------------- MODULE RealTime -------------------------------
(***************************************************************************)
(* This standard module is described in Chapter 9 of the book "Specifying  *)
(* Systems".  The type of specification described there cannot be handled  *)
(* by the TLC model checker.                                               *)
(***************************************************************************)
EXTENDS Reals 
VARIABLE now

RTBound(A, v, D, E) == 
  LET TNext(t)  ==  t' = IF <<A>>_v \/ ~(ENABLED <<A>>_v)'
                           THEN 0 
                           ELSE t + (now'-now)

      Timer(t) == (t=0)  /\  [][TNext(t)]_<<t, v, now>>

      MaxTime(t) == [](t \leq E) 

      MinTime(t) == [][A => t \geq D]_v 
  IN \EE t : Timer(t) /\ MaxTime(t) /\ MinTime(t)
-----------------------------------------------------------------------------
RTnow(v) == LET NowNext == /\ now' \in {r \in Real : r > now} 
                           /\ UNCHANGED v
            IN  /\ now \in Real 
                /\ [][NowNext]_now
                /\ \A r \in Real : WF_now(NowNext /\ (now'>r))
=============================================================================
"""#,
  "Reals": #"""
-------------------------------- MODULE Reals -------------------------------
(***************************************************************************)
(* This module provides dummy definitions of the operators that are        *)
(* defined by the real Reals module.  It is expected that any tool that    *)
(* handles specifications that use real numbers will provide its own       *)
(* implementations of these operators.  TLC currently does not handle real *)
(* numbers and produces an error if a specification requires TLC to        *)
(* evaluate the operators defined here or to evaluate any operator defined *)
(* in the Integers module that is applied to non-integer real numbers.     *)
(*                                                                         *)
(* See the book "Specifying Systems" for the real Reals module.            *)
(***************************************************************************)
EXTENDS Integers

Real  == "Reals"
a / b == CHOOSE m \in Real : m * b = a
Infinity == CHOOSE i : (i \notin Real) /\ (\A r \in Real : i > r)
=============================================================================
"""#,
  "Relation": #"""
----------------------------- MODULE Relation ------------------------------
EXTENDS Naturals, FiniteSets 
(* TLAPM does not play well with LOCAL INSTANCE.
   Reinstate the following when that issue is fixed.
LOCAL INSTANCE Naturals
LOCAL INSTANCE FiniteSets
*)

(***************************************************************************)
(* This module provides some basic operations on relations, represented    *)
(* as binary Boolean functions over some set S.                            *)
(*                                                                         *)
(* Relations are represented as functions R: S × S → BOOLEAN, where        *)
(* R[x,y] = TRUE means that x is related to y.                             *)
(*                                                                         *)
(* The module includes:                                                    *)
(*   - Basic relation properties (reflexive, symmetric, transitive, etc.)  *)
(*   - Ordering relations (partial orders, total orders)                   *)
(*   - Closure operations (transitive closure)                             *)
(*   - Connectivity analysis                                               *)
(*                                                                         *)
(* Each property has two variants:                                         *)
(*   - Direct: Takes a relation R as a Boolean function                    *)
(*   - Under: Takes a binary operator and constructs the relation          *)
(***************************************************************************)

(***************************************************************************)
(* Is the relation R reflexive over S?                                     *)
(*                                                                         *)
(* A relation is reflexive if every element is related to itself.          *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsReflexive([<<x,y>> \in {1,2}×{1,2} |-> x=y], {1,2}) = TRUE          *)
(*   IsReflexiveUnder(=, {1,2,3}) = TRUE                                   *)
(*   IsReflexiveUnder(<, {1,2,3}) = FALSE                                  *)
(***************************************************************************)
IsReflexive(R, S) == \A x \in S : R[x,x]

IsReflexiveUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsReflexive([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsReflexive([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the relation R irreflexive over set S?                               *)
(*                                                                         *)
(* A relation is irreflexive if no element is related to itself.           *)
(* This is the opposite of reflexive.                                      *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsIrreflexiveUnder(<, {1,2,3}) = TRUE                                 *)
(*   IsIrreflexiveUnder(<=, {1,2,3}) = FALSE                               *)
(***************************************************************************)
IsIrreflexive(R, S) == \A x \in S : ~ R[x,x]

IsIrreflexiveUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsIrreflexive([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsIrreflexive([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the relation R symmetric over set S?                                 *)
(*                                                                         *)
(* A relation is symmetric if x related to y implies y related to x.       *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsSymmetricUnder(=, {1,2,3}) = TRUE                                   *)
(*   IsSymmetricUnder(<, {1,2,3}) = FALSE                                  *)
(***************************************************************************)
IsSymmetric(R, S) == \A x,y \in S : R[x,y] <=> R[y,x]

IsSymmetricUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsSymmetric([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsSymmetric([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the relation R antisymmetric over set S?                             *)
(*                                                                         *)
(* A relation is antisymmetric if x related to y and y related to x        *)
(* implies x equals y.                                                     *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsAntiSymmetricUnder(<=, {1,2,3}) = TRUE                              *)
(*   IsAntiSymmetricUnder(=, {1,2,3}) = TRUE                               *)
(***************************************************************************)
IsAntiSymmetric(R, S) == \A x,y \in S : R[x,y] /\ R[y,x] => x=y

IsAntiSymmetricUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsAntiSymmetric([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsAntiSymmetric([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the relation R asymmetric over set S?                                *)
(*                                                                         *)
(* A relation is asymmetric if it's never the case that both x is related  *)
(* to y and y is related to x (unless x=y).                                *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsAsymmetricUnder(<, {1,2,3}) = TRUE                                  *)
(*   IsAsymmetricUnder(<=, {1,2,3}) = FALSE (due to reflexivity)           *)
(***************************************************************************)
IsAsymmetric(R, S) == \A x,y \in S : ~(R[x,y] /\ R[y,x])

IsAsymmetricUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsAsymmetric([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsAsymmetric([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the relation R transitive over set S?                                *)
(*                                                                         *)
(* A relation is transitive if x related to y and y related to z implies   *)
(* x related to z.                                                         *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsTransitiveUnder(<, {1,2,3}) = TRUE                                  *)
(*   IsTransitiveUnder(=, {1,2,3}) = TRUE                                  *)
(***************************************************************************)
IsTransitive(R, S) == \A x,y,z \in S : R[x,y] /\ R[y,z] => R[x,z]

IsTransitiveUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsTransitive([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsTransitive([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the set S strictly partially ordered under the (binary) relation R?  *)
(*                                                                         *)
(* A strict partial order combines irreflexivity, antisymmetry, and        *)
(* transitivity.                                                           *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsStrictlyPartiallyOrderedUnder(<, {1,2,3}) = TRUE                    *)
(*   IsStrictlyPartiallyOrderedUnder(<=, {1,2,3}) = FALSE (not irreflexive)*)
(***************************************************************************)
IsStrictlyPartiallyOrdered(R, S) ==
    /\ IsIrreflexive(R, S)
    /\ IsAntiSymmetric(R, S)
    /\ IsTransitive(R, S)

IsStrictlyPartiallyOrderedUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsStrictlyPartiallyOrdered([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsStrictlyPartiallyOrdered([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the set S (weakly) partially ordered under the (binary) relation R?  *)
(*                                                                         *)
(* A partial order (poset) combines reflexivity, antisymmetry, and         *)
(* transitivity.                                                           *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsPartiallyOrderedUnder(<=, {1,2,3}) = TRUE                           *)
(*   IsPartiallyOrderedUnder(<, {1,2,3}) = FALSE (not reflexive)           *)
(***************************************************************************)
IsPartiallyOrdered(R, S) ==
    /\ IsReflexive(R, S)
    /\ IsAntiSymmetric(R, S)
    /\ IsTransitive(R, S)

IsPartiallyOrderedUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsPartiallyOrdered([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsPartiallyOrdered([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the set S strictly totally ordered under the (binary) relation R?    *)
(*                                                                         *)
(* A strict total order is a strict partial order where any two distinct   *)
(* elements are comparable (trichotomy property).                          *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsStrictlyTotallyOrderedUnder(<, {1,2,3}) = TRUE                      *)
(***************************************************************************)
IsStrictlyTotallyOrdered(R, S) ==
    /\ IsStrictlyPartiallyOrdered(R, S)
    \* Trichotomy (R is irreflexive)
    /\ \A x,y \in S : x # y => R[x,y] \/ R[y,x]

IsStrictlyTotallyOrderedUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsStrictlyTotallyOrdered([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsStrictlyTotallyOrdered([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Is the set S totally ordered under the (binary) relation R?             *)
(*                                                                         *)
(* A total order is a partial order where any two elements are comparable. *)
(*                                                                         *)
(* Examples:                                                               *)
(*   IsTotallyOrderedUnder(<=, {1,2,3}) = TRUE                             *)
(***************************************************************************)
IsTotallyOrdered(R, S) ==
    /\ IsPartiallyOrdered(R, S)
    /\ \A x,y \in S : R[x,y] \/ R[y,x]

IsTotallyOrderedUnder(op(_,_), S) ==
\* revert to the following syntax once TLAPS uses SANY
\* (https://github.com/tlaplus/tlapm/issues/213)
\*    IsTotallyOrdered([<<x,y>> \in S \X S |-> op(x,y)], S)
    IsTotallyOrdered([p \in S \X S |-> op(p[1], p[2])], S)

(***************************************************************************)
(* Compute the transitive closure of relation R over set S.                *)
(***************************************************************************)
TransitiveClosure(R, S) ==
  LET N == Cardinality(S)
      trcl[n \in Nat] == 
          [x,y \in S |-> IF n=0 THEN R[x,y]
                         ELSE \/ trcl[n-1][x,y]
                              \/ \E z \in S : trcl[n-1][x,z] /\ trcl[n-1][z,y]]
  IN  trcl[N]

(***************************************************************************)
(* Compute the reflexive transitive closure of relation R over set S.      *)
(***************************************************************************)
ReflexiveTransitiveClosure(R, S) ==
  LET trcl == TransitiveClosure(R,S)
  IN  [x,y \in S |-> x=y \/ trcl[x,y]]

(***************************************************************************)
(* Is the relation R connected over set S, i.e. does there exist a path    *)
(* between two arbitrary elements of S?                                    *)
(***************************************************************************)
IsConnected(R, S) ==
  LET rtrcl == ReflexiveTransitiveClosure(R,S)
  IN  \A x,y \in S : rtrcl[x,y]

=============================================================================
"""#,
  "SVG": #"""
---------------------------- MODULE SVG ----------------------------
LOCAL INSTANCE Integers

\* These definitions are replaced by TLC's Java overrides.
SVGElemToString(elem) == TRUE
NodeOfRingNetwork(cx, cy, r, n, m) == [x |-> 0, y |-> 0]
PointOnLine(from, to, segment) ==
    [x |-> from.x + ((to.x - from.x) \div segment),
     y |-> from.y + ((to.y - from.y) \div segment)]
====
"""#,
  "Sequences": #"""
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
"""#,
  "SequencesExt": #"""
---------------------------- MODULE SequencesExt ----------------------------
EXTENDS Sequences, Naturals, FiniteSets, FiniteSetsExt, Folds, Functions, Bags, TLC
\* TLAPM does not play well with LOCAL INSTANCE, reinstate the following
\* when that issue is fixed.
\* LOCAL INSTANCE Sequences
\* LOCAL INSTANCE Naturals
\* LOCAL INSTANCE FiniteSets
\* LOCAL INSTANCE FiniteSetsExt
\* LOCAL INSTANCE Folds
\* LOCAL INSTANCE Functions
\* LOCAL INSTANCE Bags
\* LOCAL INSTANCE TLC
  (*************************************************************************)
  (* Imports the definitions from the modules, but doesn't export them.    *)
  (*************************************************************************)

-----------------------------------------------------------------------------

(*************************************************************************)  
(* Convert a sequence to the set of its elements (sequence image).       *)
(*                                                                       *)
(* Returns the set of all elements that appear in the sequence,          *)
(* effectively removing duplicates and order. The cardinality of the     *)
(* result is at most the length of the sequence.                         *)
(*                                                                       *)
(* Examples:                                                             *)
(*   ToSet(<<>>) = {}                                                    *)
(*   ToSet(<<1>>) = {1}                                                  *)
(*   ToSet(<<1,2,3>>) = {1,2,3}                                          *)
(*   ToSet(<<1,1,2>>) = {1,2}                                            *)
(*                                                                       *)
(* See: https://en.wikipedia.org/wiki/Image_(mathematics)                *)
(*************************************************************************)
ToSet(s) ==
  { s[i] : i \in DOMAIN s }

(**************************************************************************)
(* Convert a sequence to the bag (i.e. multi-set) of its elements.        *)
(* Cf. standard module Bags.tla and community module BagsExt.tla.         *)
(**************************************************************************)
ToBag(s) ==
  [x \in Range(s) |-> Cardinality({i \in DOMAIN s : s[i] = x})]

(**************************************************************************)
(* Convert a set to some sequence that contains all the elements of the   *)
(* set exactly once, and contains no other elements.                      *)
(**************************************************************************)
SetToSeq(S) == 
  CHOOSE f \in [1..Cardinality(S) -> S] : IsInjective(f)

(**************************************************************************)
(* Convert the set S to a set containing all sequences containing the     *)
(* elements of S exactly once and no other elements.                      *)
(* Example:                                                               *)
(*    SetToSeqs({}), {<<>>}                                               *)
(*    SetToSeqs({"t","l"}) = {<<"t","l">>, <<"l","t">>}                   *) 
(**************************************************************************)
SetToSeqs(S) == 
  LET D == 1..Cardinality(S)
  IN { f \in [D -> S] : \A i,j \in D : i # j => f[i] # f[j] }

(**************************************************************************)
(* Convert a set to a sorted sequence that contains all the elements of   *)
(* the set exactly once, and contains no other elements.                  *)
(**************************************************************************)
SetToSortSeq(S, op(_,_)) ==
  SortSeq(SetToSeq(S), op)

(**************************************************************************)
(* Convert the set S to a set containing all k-permutations of elements   *)
(* of S for k \in 0..Cardinality(S).                                      *)
(* Example:                                                               *)
(*    SetToAllKPermutations({}) = {<<>>}                                  *)
(*    SetToAllKPermutations({"a"}) = {<<>>, <<"a">>}                      *)
(*    SetToAllKPermutations({"a","b"}) =                                  *)
(*                    {<<>>, <<"a">>, <<"b">>,<<"a","b">>, <<"b","a">>}   *)
(**************************************************************************)
SetToAllKPermutations(S) ==
  UNION { SetToSeqs(s) : s \in SUBSET S  }

(***************************************************************************)
(* TupleOf(s, 3) = s \X s \X s                                             *)
(***************************************************************************)
TupleOf(set, n) == 
  [1..n -> set]

(***************************************************************************)
(* All sequences up to length n with all elements in set.  Includes empty  *)
(* sequence.                                                               *)
(***************************************************************************)
SeqOf(set, n) == 
  UNION {[1..m -> set] : m \in 0..n}

(***************************************************************************)
(* An alias for SeqOf to make the connection to Sequences!Seq, which is    *)
(* the unbounded version of BoundedSeq.                                    *)
(***************************************************************************)
BoundedSeq(S, n) ==
  SeqOf(S, n)

-----------------------------------------------------------------------------

(**************************************************************************)
(* TRUE iff the element e \in ToSet(s).                                   *)
(**************************************************************************)
Contains(s, e) ==
  \E i \in 1..Len(s) : s[i] = e

(**************************************************************************)
(* TRUE iff the sequence s is sorted with respect to the binary           *)
(* relation op, i.e. op(s[i], s[j]) holds for every pair of positions     *)
(* i, j in the domain of s with i < j.                                    *)
(*                                                                        *)
(* No assumptions are made about op; its meaning is fixed by the          *)
(* caller.  When op is a strict order (irreflexive and transitive),       *)
(* s is strictly increasing and therefore duplicate-free; when op is      *)
(* a reflexive relation such as <=, equal elements may be adjacent.       *)
(* Instantiating op with the converse relation sorts s in the             *)
(* opposite direction.  The empty sequence and every singleton are        *)
(* vacuously sorted under any op.                                         *)
(*                                                                        *)
(* Examples:                                                              *)
(*   IsSorted(<<>>,      <)  = TRUE                                       *)
(*   IsSorted(<<5>>,     <)  = TRUE                                       *)
(*   IsSorted(<<1, 2, 3>>, <)  = TRUE                                     *)
(*   IsSorted(<<1, 2, 2>>, <)  = FALSE    (not strictly increasing)       *)
(*   IsSorted(<<1, 2, 2>>, <=) = TRUE                                     *)
(*   IsSorted(<<3, 2, 1>>, <)  = FALSE                                    *)
(*   IsSorted(<<3, 2, 1>>, >)  = TRUE                                     *)
(**************************************************************************)
IsSorted(s, op(_, _)) ==
  \A i, j \in 1..Len(s) : i < j => op(s[i], s[j])

(**************************************************************************)
(* Reverse the given sequence s:  Let l be Len(s) (length of s).          *)
(* Equals a sequence s.t. << S[l], S[l-1], ..., S[1]>>                    *)
(**************************************************************************)
Reverse(s) ==
  [ i \in 1..Len(s) |-> s[(Len(s) - i) + 1] ]

(************************************************************************)
(* The sequence s with e removed or s iff e \notin Range(s)             *)
(************************************************************************)
Remove(s, e) ==
    SelectSeq(s, LAMBDA t: t # e)

(*************************************************************************)
(* Equals the sequence s except that all occurrences of element old are  *)
(* replaced with the element new.                                        *)
(*************************************************************************)
ReplaceAll(s, old, new) ==
  [i \in 1 .. Len(s) |-> IF s[i] = old THEN new ELSE s[i]]

-----------------------------------------------------------------------------

(*************************************************************************)
(* Selects the index of the first element such that Test(seq[i]) is true *)
(* Equals 0 if Test(seq[i]) is FALSE for all elements.                   *)
(*************************************************************************)
SelectInSeq(seq, Test(_)) ==
  LET I == { i \in 1..Len(seq) : Test(seq[i]) }
  IN IF I # {} THEN Min(I) ELSE 0

(*************************************************************************)
(* Selects the index of the first element in seq such that Test(seq[i])  *)
(* is TRUE for this elements in from..to.  Equals 0 if Test(seq[i]) is   *)
(* FALSE for all elements.                                               *)
(*************************************************************************)
SelectInSubSeq(seq, from, to, Test(_)) ==
  LET I == { i \in from..to : Test(seq[i]) }
  IN IF I # {} THEN Min(I) ELSE 0

(*************************************************************************)
(* Selects the index of the last element such that Test(seq[i]) is true  *)
(* Equals 0 if Test(seq[i]) is FALSE for all elements.                   *)
(*************************************************************************)
SelectLastInSeq(seq, Test(_)) ==
  LET I == { i \in 1..Len(seq) : Test(seq[i]) }
  IN IF I # {} THEN Max(I) ELSE 0

(*************************************************************************)
(* Selects the index of the last element in seq such that Test(seq[i])   *)
(* is TRUE for this elements in from..to.  Equals 0 if Test(seq[i]) is   *)
(* FALSE for all elements.                                               *)
(*************************************************************************)
SelectLastInSubSeq(seq, from, to, Test(_)) ==
  LET I == { i \in from..to : Test(seq[i]) }
  IN IF I # {} THEN Max(I) ELSE 0

-----------------------------------------------------------------------------

\* The operators below up to including IsStrictSuffix have been extracted 
\* from the TLAPS module SequencesTheorems.tla as of 10/14/2019.  The original
\* comments have been partially rewritten.

(**************************************************************************)
(* Inserts element e at the position i moving the original element to i+1 *)
(* and so on.  In other words, a sequence t s.t.:                         *)
(*   /\ Len(t) = Len(s) + 1                                               *)
(*   /\ t[i] = e                                                          *)
(*   /\ \A j \in 1..(i - 1): t[j] = s[j]                                  *)
(*   /\ \A k \in (i + 1)..Len(s): t[k + 1] = s[k]                         *)
(**************************************************************************)
InsertAt(s, i, e) ==
  SubSeq(s, 1, i-1) \o <<e>> \o SubSeq(s, i, Len(s))

(**************************************************************************)
(* Replaces the element at position i with the element e.                 *)
(**************************************************************************)
ReplaceAt(s, i, e) ==
  [s EXCEPT ![i] = e]
  
(**************************************************************************)
(* Replaces the element at position i shortening the length of s by one.  *)
(**************************************************************************)
RemoveAt(s, i) == 
  SubSeq(s, 1, i-1) \o SubSeq(s, i+1, Len(s))

(************************************************************************)
(* The sequence s with the first occurrence of e removed or s           *)
(* iff e \notin Range(s)                                                *)
(************************************************************************)
RemoveFirst(s, e) ==
    IF \E i \in 1..Len(s): s[i] = e
    THEN RemoveAt(s, SelectInSeq(s, LAMBDA v: v = e))
    ELSE s

(************************************************************************)
(* The sequence s with the first element removed s.t. Test(e) or s      *)
(* iff e \notin Range(s)                                                *)
(************************************************************************)
RemoveFirstMatch(s, Test(_)) ==
    IF \E i \in 1..Len(s): Test(s[i])
    THEN RemoveAt(s, SelectInSeq(s, Test))
    ELSE s

-----------------------------------------------------------------------------

(************************************************************************)
(* Cons prepends an element at the beginning of a sequence.             *)
(************************************************************************)
Cons(elt, seq) == 
    <<elt>> \o seq

(************************************************************************)
(* Reverses the operands of Sequences!Append for better compatibility   *)
(* with FoldFunction below.                                             *)
(* Example:                                                             *)
(*  FoldSeq(LAMBDA x,y: {x} \cup y, {}, <<1,2,1>>) = Range(<<1,2,1>>)   *)
(************************************************************************)
Snoc(elt, seq) == 
    Append(seq, elt)

(**************************************************************************)
(* The sequence formed by removing its last element.                      *)
(**************************************************************************)
Front(s) == 
  SubSeq(s, 1, Len(s)-1)

(**************************************************************************)
(* The last element of the sequence.                                      *)
(**************************************************************************)
Last(s) ==
  s[Len(s)]

-----------------------------------------------------------------------------

(**************************************************************************)
(* TRUE iff the sequence s is a prefix of the sequence t, s.t.            *)
(* \E u \in Seq(Range(t)) : t = s \o u. In other words, there exists      *)
(* a suffix u that with s prepended equals t.                             *)
(**************************************************************************)
IsPrefix(s, t) ==
  Len(s) <= Len(t) /\ SubSeq(s, 1, Len(s)) = SubSeq(t, 1, Len(s))

(**************************************************************************)
(* TRUE iff the sequence s is a prefix of the sequence t and s # t        *)
(**************************************************************************)
IsStrictPrefix(s,t) ==
  IsPrefix(s, t) /\ s # t

(**************************************************************************)
(* TRUE iff the sequence s is a suffix of the sequence t, s.t.            *)
(* \E u \in Seq(Range(t)) : t = u \o s. In other words, there exists a    *)
(* prefix that with s appended equals t.                                  *)
(**************************************************************************)
IsSuffix(s, t) ==
  IsPrefix(Reverse(s), Reverse(t))

(**************************************************************************)
(* TRUE iff the sequence s is a suffix of the sequence t and s # t        *)
(**************************************************************************)
IsStrictSuffix(s, t) ==
  IsSuffix(s,t) /\ s # t
  
-----------------------------------------------------------------------------

(**************************************************************************)
(* The set of prefixes of the sequence s, including the empty sequence.   *)
(**************************************************************************)
Prefixes(s) ==
  \* 0.. for <<>>
  { SubSeq(s, 1, l) : l \in 0..Len(s) }

(**************************************************************************)
(* The set of all sequences that are prefixes of the set of sequences S.  *)
(**************************************************************************)
CommonPrefixes(S) ==
  LET P == UNION { Prefixes(seq) : seq \in S }
  IN { prefix \in P : \A t \in S: IsPrefix(prefix, t) }

(**************************************************************************)
(* The longest common prefix of the sequences in the set S.               *)
(**************************************************************************)
LongestCommonPrefix(S) ==
  CHOOSE longest \in CommonPrefixes(S):  \* there can only be one LCP => CHOOSE
          \A other \in CommonPrefixes(S):
              Len(other) <= Len(longest)

(**************************************************************************)
(* The set of suffixes of the sequence s, including the empty sequence.   *)
(**************************************************************************)
Suffixes(s) ==
  { SubSeq(s, l, Len(s)) : l \in 1..Len(s) } \cup {<<>>}

-----------------------------------------------------------------------------

(***************************************************************************)
(*   Range(a % b) = 0..b-1, but DOMAIN seq = 1..Len(seq).                  *)
(*   So to do modular arithmetic on sequences we need to                   *)
(*   map 0 to b.                                                           *)
(***************************************************************************)
SeqMod(a, b) == 
  IF a % b = 0 THEN b ELSE a % b


(***************************************************************************)
(* An alias of FoldFunction that combines all elements of seq using op,    *)
(* in an unspecified order. The result is                                  *)
(*    op(seq[i],op(seq[j], ..., op(seq[k],base) ...))                      *)
(*                                                                         *)
(* op should be associative and commutative, because we can not assume a   *)
(* particular ordering of i, j, and k                                      *)
(*                                                                         *)
(* Example:                                                                *)
(*  FoldSeq(LAMBDA x,y: {x} \cup y, {}, <<1,2,1>>) = Range(<<1,2,1>>)      *)
(***************************************************************************)
FoldSeq(op(_, _), base, seq) == 
  FoldFunction(op, base, seq)

(***************************************************************************)
(* FoldLeft folds op on all elements of seq from left to right, starting   *)
(* with the first element and base. The resulting function is:             *)
(*    op(op(...op(base,f[0]), ...f[n-1]), f[n])                            *)
(*                                                                         *)
(*                                                                         *)
(* Example:                                                                *)
(*    LET cons(x,y) == <<x,y>>                                             *)
(*    IN FoldLeft(cons, 0, <<3,1,2>>) = << << <<0,3>>, 1>>, 2>>            *)
(***************************************************************************)
FoldLeft(op(_, _), base, seq) == 
  MapThenFoldSet(LAMBDA x,y : op(y,x), base,
                 LAMBDA i : seq[i],
                 LAMBDA S : Max(S),
                 DOMAIN seq)

(***************************************************************************)
(* FoldRight folds op on all elements of seq from right to left, starting  *)
(* with the last element and base. The resulting function is:              *)
(*    op(f[0],op(f[1], ..., op(f[n],base) ...))                            *)
(*                                                                         *)
(*                                                                         *)
(* Example:                                                                *)
(*    LET cons(x,y) == <<x,y>>                                             *)
(*    IN FoldRight(cons, <<3,1,2>>, 0 ) = << 3, << 1, <<2,0>> >> >>        *)
(***************************************************************************)
FoldRight(op(_, _), seq, base) == 
  MapThenFoldSet(op, base,
                 LAMBDA i : seq[i],
                 LAMBDA S : Min(S),
                 DOMAIN seq)

(***************************************************************************)
(* FoldLeftDomain folds op on the domain of seq, i.e., the seq's indices,  *)
(* starting at the lowest index.                                           *) 
(***************************************************************************)
FoldLeftDomain(op(_, _), base, seq) == 
  FoldLeft(op, base, [i \in DOMAIN seq |-> i])

(***************************************************************************)
(* FoldRightDomain folds op on the domain of seq, i.e., the seq's indices, *)
(* starting at the highest index.                                          *)
(***************************************************************************)
FoldRightDomain(op(_, _), seq, base) == 
  FoldRight(op, [i \in DOMAIN seq |-> i], base)

-----------------------------------------------------------------------------

(**************************************************************************)
(* A sequence of all elements from all sequences in the sequence  seqs  . *)
(*                                                                        *)
(* Examples:                                                              *)
(*                                                                        *)
(*  FlattenSeq(<< <<1,2>>, <<1>> >>) = << 1, 2, 1 >>                      *)
(*  FlattenSeq(<< <<"a">>, <<"b">> >>) = <<"a", "b">>                     *)
(*  FlattenSeq(<< "a", "b" >>) = "ab"                                     *)
(**************************************************************************)
FlattenSeq(seqs) ==
  IF Len(seqs) = 0 THEN seqs ELSE
    \* Not via  FoldSeq(\o, <<>>, seqs)  here to support strings with TLC.
    LET flatten[i \in 1..Len(seqs)] ==
        IF i = 1 THEN seqs[i] ELSE flatten[i-1] \o seqs[i]
    IN flatten[Len(seqs)]

(**************************************************************************)
(* A sequence of pairs where the i-th pair is formed from the i-th        *)
(* element of s and the i-th element of t. The length of the result       *)
(* sequence is the minimum of the lengths of s and t.                     *)
(*                                                                        *)
(* Examples:                                                              *)
(*                                                                        *)
(*  Zip(<< >>, << >>) = << >>                                             *)
(*  Zip(<<"a">>, <<"b">>) = << <<"a", "b">> >>                            *)
(*  Zip(<<1, 3>>, <<2, 4>>) = <<<<1, 2>>, <<3, 4>>>>                      *)
(*  FlattenSeq(Zip(<<1, 3>>, <<2, 4>>)) = <<1, 2, 3, 4>>>>                *)
(*  Zip(<< >>, <<1, 2, 3>>) = << >>                                       *)
(*  Zip(<<"a", "b", "c">>, <<1>>) = << <<"a", 1>> >>                      *)
(**************************************************************************)
Zip(s, t) ==
  LET l == IF Len(s) <= Len(t) THEN Len(s) ELSE Len(t)
  IN  [ i \in 1 .. l |-> <<s[i], t[i] >> ]

(**************************************************************************)
(* A sequence where the i-th tuple contains the i-th element of  s  and   *)
(*   t  in this order.  Not defined for  Len(s) # Len(t)                  *)
(*                                                                        *)
(* Examples:                                                              *)
(*                                                                        *)
(*  Interleave(<< >>, << >>) = << >>                                      *)
(*  Interleave(<<"a">>, <<"b">>) = << <<"a">>, <<"b">> >>                 *)
(*  Interleave(<<1,3>>, <<2,4>>) = <<<<1>>, <<2>>, <<3>>, <<4>>>>         *)
(*  FlattenSeq(Interleave(<<1,3>>,<<2,4>>)) = <<1, 2, 3, 4>>              *)
(**************************************************************************)
Interleave(s, t) ==
  CASE Len(s) = Len(t) /\ Len(s) > 0 ->
        LET u[ i \in 1..Len(s) ] == 
                IF i = 1 THEN << <<s[i]>> >> \o << <<t[i]>> >>
                ELSE u[i-1] \o << <<s[i]>> >> \o << <<t[i]>> >>
        IN Last(u)
    \* error "Interleave: sequences must have same length"
    \* <<>> is the identity of \o, which is what the arm above builds the
    \* result with, so Len(Interleave(s, t)) = 2 * Len(s) holds for the empty
    \* sequence as well.  It also matches the other operators of this module
    \* on an empty argument, such as Zip, FlattenSeq, and Reverse.
    [] Len(s) = Len(t) /\ Len(s) = 0 -> << >>

(**************************************************************************)
(* The set of all subsequences of the sequence  s  .  Note that the empty *)
(* sequence  <<>>  is defined to be a subsequence of any sequence.        *)
(**************************************************************************)
SubSeqs(s) ==
  { SubSeq(s, i+1, j) : i, j \in 0..Len(s) }

(**************************************************************************)
(* SubSeqs(s)                                                             *)
(*      \cup                                                              *)
(*         { subsequences of s, with arbitrarily many elts removed }      *)
(*                                                                        *)
(* Example:                                                               *)
(*  AllSubSeqs(<<1,2,3,4>>) =                                             *)
(*       {<<>>, <<1>>, <<2>>, <<3>>, <<4>>,                               *)
(*        <<1, 2>>, <<1, 3>>, <<1, 4>>,                                   *)
(*        <<2, 3>>, <<2, 4>>, <<3, 4>>,                                   *)
(*        <<1, 2, 3>>, <<1, 2, 4>>, <<1, 3, 4>>, <<2, 3, 4>>,             *)
(*        <<1, 2, 3, 4>>}                                                 *)
(**************************************************************************)
AllSubSeqs(s) ==
  { FoldFunction(Snoc, <<>>, [ i \in D |-> s[i] ]) : D \in SUBSET DOMAIN s }

(**************************************************************************)
(* The (1-based) index of the beginning of the subsequence  s  of the     *)
(* sequence  t  .  If  s  appears in  t  multiple times, this equals the  *)
(* lowest index.                                                          *)
(* For example:  IndexFirstSubSeq(<<1>>, <<1,1,1>>) = 1                   *)
(**************************************************************************)
IndexFirstSubSeq(s, t) ==
  LET last == CHOOSE i \in 0..Len(t) :
                /\ s \in SubSeqs(SubSeq(t, 1, i))
                /\ \A j \in 0..i-1 : s \notin SubSeqs(SubSeq(t, 1, j))
  IN last - (Len(s) - 1)

(**************************************************************************)
(* The sequence  t  with its subsequence  s  at position  i  replaced by  *)
(* the sequence  r  .                                                     *)
(**************************************************************************)
ReplaceSubSeqAt(i, r, s, t) ==
  LET prefix == SubSeq(t, 1, i - 1)
      suffix == SubSeq(t, i + Len(s), Len(t))
  IN prefix \o r \o suffix 

(**************************************************************************)
(* The sequence  t  with its subsequence  s  replaced by the sequence  r  *)
(**************************************************************************)
ReplaceFirstSubSeq(r, s, t) ==
  IF s \in SubSeqs(t)
  THEN ReplaceSubSeqAt(IndexFirstSubSeq(s, t), r, s, t)
  ELSE t

(**************************************************************************)
(* The sequence  t  with all subsequences  s  replaced by the sequence  r *)
(* Overlapping replacements are disambiguated by choosing the occurrence  *)
(* closer to the beginning of the sequence.                               *)
(*                                                                        *)
(* Examples:                                                              *)
(*                                                                        *)
(*  ReplaceAllSubSeqs(<<>>,<<>>,<<>>) = <<>>                              *)
(*  ReplaceAllSubSeqs(<<4>>,<<>>,<<>>) = <<4>>                            *)
(*  ReplaceAllSubSeqs(<<2>>,<<3>>,<<1,3>>) = <<1,2>>                      *)
(*  ReplaceAllSubSeqs(<<2,2>>,<<1,1>>,<<1,1,1>>) = <<2,2,1>>              *)
(**************************************************************************)
ReplaceAllSubSeqs(r, s, t) ==
  CASE s = t -> r
    [] r = s -> t  \* TLC optimization
    [] s # t /\ Len(s) = 0 ->
        LET z == Interleave([i \in 1..Len(t) |-> r], [i \in 1..Len(t) |-> <<t[i]>>])
        IN FlattenSeq(FlattenSeq(z))
    [] s # t /\ Len(s) > 0 /\ s \in SubSeqs(t) ->
        \* Not defined recursively to avoid infinite loops.
        LET match(f) == { i \in 1..Len(f) : s = f[i] }
            comp(p, q) == \A i \in 1..Len(p) : p[i] <= q[i]
            \* TODO: Replace with Seq(Seq(Range(t))) once *total* Java module
            \*       override in place. The current override handles only the
            \*       case where the parameters are strings (hence Range("abc") 
            \*       not a problem with TLC).
            R == BoundedSeq(BoundedSeq(Range(t), Len(t)), Len(t))
            \* A) Matches the input t.
            S == { f \in R : FlattenSeq(f) = t }
            \* B) Has the max number of matches...
            T == { f \in S : \A g \in S : 
                    Cardinality(match(g)) <= Cardinality(match(f)) }
            \* C) ...of min (leftmost) matches.
            u == CHOOSE f \in T : 
                    \A g \in T : comp(
                        SetToSortSeq(match(f), <), SetToSortSeq(match(g), <))
        IN FlattenSeq([i \in 1..Len(u) |-> IF s = u[i] THEN r ELSE u[i]])
    [] OTHER -> t

=============================================================================
"""#,
  "Statistics": #"""
------------------------- MODULE Statistics -------------------------
EXTENDS Naturals

(***************************************************************************)
(* Performs a Chi-square goodness of fit test evaluating the null          *)
(* hypothesis that the observed counts conform to the frequency            *)
(* distribution described by the expected counts, with significance level  *)
(* alpha.                                                                  *)
(* From:                                                                   *)
(* https://commons.apache.org/proper/commons-math/javadocs/api-3.6.1/      *)
(* org/apache/commons/math3/stat/inference/ChiSquareTest.html              *)
(***************************************************************************)
ChiSquare(expected, actual, alpha) ==
    \* TODO: specify the ChiSquare test
    TRUE

=========================================================================
 
"""#,
  "TLC": #"""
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
"""#,
  "TLCExt": #"""
------------------------------- MODULE TLCExt -------------------------------

LOCAL INSTANCE TLC
LOCAL INSTANCE Integers
  (*************************************************************************)
  (* Imports the definitions from the modules, but doesn't export them.    *)
  (*************************************************************************)

-----------------------------------------------------------------------------

\* AssertEq(a, b) is logically equivalent to the expression 'a = b'. If a and b are not equal, 
\* however, AssertEq(a, b) will print out the values of 'a' and 'b'. If the two values are equal,
\* nothing will be printed.
AssertEq(a, b) == 
    IF a # b THEN
        /\ PrintT("Assertion failed")
        /\ PrintT(a)
        /\ PrintT(b)
        /\ a = b
    ELSE a = b


AssertError(err, exp) ==
    LET FailsEval(e) == CHOOSE b \in BOOLEAN : TRUE \* Expression failed to evaluate. 
        TLCError     == CHOOSE s \in STRING  : TRUE \* TLC error string.
    IN IF FailsEval(exp) THEN Assert(err = TLCError, TLCError) ELSE TRUE

-----------------------------------------------------------------------------

TLCGetOrDefault(key, defaultVal) ==
  CHOOSE n : TRUE

TLCGetAndSet(key, Op(_,_), val, defaultVal) ==
  LET oldVal == TLCGetOrDefault(key, defaultVal)
  IN CHOOSE v \in {oldVal} : TLCSet(key, Op(oldVal, val))

-----------------------------------------------------------------------------

(* HERE BE DRAGONS! The operators below are experimental! You will probably not need them! *)

CounterExample ==
    (****************************************************************************)
    (* In the scope of POSTCONDITION, the operator CounterExample is equivalent *)
    (* to a (directed) graph represented as [state: States, action: Actions]    *)
    (* with                                                                     *)
    (*   States \subseteq [ Variables -> Values ]                               *)
    (* and                                                                      *)
    (*  Actions \subseteq                                                       *)
    (*            (CounterExample.state \X Action \X CounterExample.state).     *)
    (* If TLC found no violations, then CounterExample.states equals {} and     *)
    (* CounterExample.actions equals {}.  If only initial state violates a      *)
    (* (safety) property, CounterExample.state is a set of those states, and    *)
    (* CounterExample.actions = {}.                                             *)
    (****************************************************************************)
    TRUE

ToTrace(CE) ==
	(* 
	This definition is implemented by the TLCExt#toTrace Java module override. It
	is commented because FiniteSetsExt is part of the CommunityModules, but not
	tla2tools.

	LET F == INSTANCE FiniteSetsExt
	IN F!FoldSet(LAMBDA a, acc: acc @@ [n \in {a[1]} |-> a[2]], [n \in {} |-> n], CounterExample.state)

	*)
	TRUE 

-----------------------------------------------------------------------------

Trace == <<>>

TLCModelValue(str) ==
  (******************************************************************************)
  (* A model value is an unspecified value that TLC considers to be unequal to  *)
  (* any value that you can express in TLA+.                                    *)
  (*                                                                            *)
  (* In most cases, TLC model values can and should be declared via the TLC     *)
  (* config file.  However, for large sets of model values, it can become       *)
  (* tedious to enumerate them explicitly. Large sets of model values usually   *)
  (* appear when simulating TLA+ specs with TLC. The following example defines  *)
  (* a set of 32 model values:                                                  *)
  (*                                                                            *)
  (*  SetOfModelValues == {TLCModelValue("T_MV" \o ToString(i)) : i \in 1..32}  *)
  (*                                                                            *)
  (* As a matter of fact, the example defines a set of "typed" model values:    *)
  (* TLC considers a typed model value to be unequal to any other model value   *)
  (* of the same type.  However, it produces an error when evaluating an        *)
  (* expression requires it to determine if a typed model value is equal to any *)
  (* value other than a model value of the same type or an ordinary model       *)
  (* value.                                                                     *)
  (*                                                                            *)
  (* A model-value type consists of a single letter, so there are 52 different  *)
  (* types because  a  and  A  are different types.  (TLC actually accepts      *)
  (* digits and underscore as types; don't use them.)  A model value has type   *)
  (* T  if and only if its name begins with the two characters  T_ .            *)
  (*                                                                            *)
  (* TLCModelValue may only appear in constant definitions!  Expect bogus       *)
  (* behavior if TLCModelValue appears in the behavior spec, constraints,       *)
  (* invariants, or properties.                                                 *)
  (******************************************************************************)
  CHOOSE v: ToString(v) = str

TLCDefer(expression) ==
  (******************************************************************************)
  (* Defer evaluation of expression to some later time or never.                *)
  (*                                                                            *)
  (* For TLC's simulation mode, later is defined as the point of time when      *)
  (* simulation has chosen a successor state to extend the prefix of the        *)
  (* current behavior.                                                          *)
  (*                                                                            *)
  (* A use case is TLCDefer(TLCSet(42, someVal)), which sets someVal only       *)
  (* for the states of the behavior and not the set of all successor states     *)
  (* of all states in the behavior.                                             *)
  (******************************************************************************)
  TRUE

-----------------------------------------------------------------------------

TLCNoOp(val) ==
  (******************************************************************************)
  (* No-operation operator (does nothing).  Only useful to debug TLC's          *)
  (* evaluator that is written in Java: Insert TLCNoOp into the expression      *)
  (* whose evaluation you wish to debug and set a breakpoint in this            *)
  (* operator's Java module override TLCExt#tlcNoOp in TLCExt.java.             *)
  (******************************************************************************)
  val


PickSuccessor(exp) ==
  (******************************************************************************)
  (* When set as an action constraint in the configuration file, interactively  *)
  (* pick successor states during state exploration, iff the expression exp     *)
  (* evaluates to FALSE.  To always pick successor states manually, use         *)
  (* PickSuccessor(FALSE). To pick successor states when the current prefix of  *)
  (* behaviors exceeds 22 states, use PickSuccessor(TLCGet("level") < 23).      *)
  (* Evaluates to TRUE when evaluated in the context of a constant- or          *)
  (* state-level formula.  Also evaluates to TRUE if PickSuccessor appears as   *)
  (* part of the next-state relation and the successor state has not been       *)
  (* fully determined yet.                                                      *)
  (******************************************************************************)
  IF (exp)
  THEN TRUE
  ELSE CHOOSE bool \in BOOLEAN : TRUE 

-----------------------------------------------------------------------------

TLCCache(expression, closure) ==
  (******************************************************************************)
  (* Equals the value that an earlier evaluation of the expression evaluated to *)
  (* iff the closure of the earlier evaluation and this evaluation are equal.   *)
  (*                                                                            *)
  (* Works in constant and state-level contexts.                                *)
  (******************************************************************************)
  expression

TLCFP(var) ==
  (******************************************************************************)
  (* Equals the value that TLC gives to the given input when the value is       *)
  (* being fingerprinted.                                                       *)
  (* Implementation note: Equals the lower 32 bits until TLC supports longs     *)
  (******************************************************************************)
  CHOOSE i \in Int: TRUE

-----------------------------------------------------------------------------

TLCEvalDefinition(definitionName) ==
  (******************************************************************************)
  (* Equals the value of the definition with the given name.                    *)
  (* Throws an error if the definition cannot be found.                         *)
  (******************************************************************************)
  TRUE \* TODO

============================================================================
"""#,
  "Toolbox": #"""
----------------------------- MODULE Toolbox --------------------------------
(***************************************************************************)
(*                                                                         *)
(***************************************************************************)
LOCAL INSTANCE Naturals   \* a + b
LOCAL INSTANCE FiniteSets \* Cardinality
LOCAL INSTANCE TLC        \* TLCGet

-----------------------------------------------------------------------------

(* Trace Exploration *)

_TETrace ==
    CHOOSE f \in [ (Nat \ {0}) -> STRING ] : TRUE

LOCAL _TETraceLength == Cardinality(DOMAIN _TETrace)

\* When evaluated as part of a TLC ALIAS expression, `_TEPosition` should be
\* redefined as `TLCGet("level"), or replace with `TLCGet(level)` right away.
\* The definition below accounts for several "peculiarities" of the
\* Toolbox's trace exploration.
_TEPosition == 
    IF TLCGet("level") >= _TETraceLength
       THEN _TETraceLength
       ELSE IF TLCGet("level") = 0 THEN 1 ELSE TLCGet("level")

=============================================================================
"""#,
  "UndirectedGraphs": #"""
------------------------- MODULE UndirectedGraphs ----------------------------
(****************************************************************************)
(* Representation of undirected graphs in TLA+. In contrast to module       *)
(* Graphs, edges are represented as unordered pairs {a,b} of nodes, thus    *)
(* enforcing symmetry.                                                      *)
(* The definitions of the operators SimplePath, AreConnectedIn, and         *)
(* ConnectedComponents are overridden by TLC with methods defined in        *)
(* tlc2/overrides/UndirectedGraphs.java.                                    *)
(****************************************************************************)
LOCAL INSTANCE Naturals
LOCAL INSTANCE Sequences
LOCAL INSTANCE SequencesExt
LOCAL INSTANCE FiniteSets
LOCAL INSTANCE Folds
LOCAL INSTANCE Functions

IsUndirectedGraph(G) ==
   /\ G = [node |-> G.node, edge |-> G.edge]
   /\ \A e \in G.edge : \E a,b \in G.node : e = {a,b}

IsLoopFreeUndirectedGraph(G) ==
   /\ G = [node |-> G.node, edge |-> G.edge]
   /\ \A e \in G.edge : \E a,b \in G.node : a # b /\ e = {a,b}

UndirectedSubgraph(G) ==
   {H \in [node : SUBSET G.node, edge : SUBSET G.edge] : IsUndirectedGraph(H)}

-----------------------------------------------------------------------------
(****************************************************************************)
(* A path in a graph is a non-empty sequence of nodes connected by edges.   *)
(* A simple path is a path that does not contain duplicate nodes.           *)
(* Two nodes m and n are connected if there exists a path from m to n.      *)
(* A graph is strongly connected if all of its nodes are connected.         *)
(****************************************************************************)
Path(G) == {p \in Seq(G.node) :
             /\ p # << >>
             /\ \A i \in 1..(Len(p)-1) : {p[i], p[i+1]} \in G.edge}

SimplePath(G) ==
  { p \in Path(G) : \A i,j \in 1..Len(p) : p[i] = p[j] => i = j }

AreConnectedIn(m, n, G) ==
  \E p \in Path(G) : (p[1] = m) /\ (p[Len(p)] = n)

-----------------------------------------------------------------------------
(****************************************************************************)
(* The (maximal) connected components are the maximal non-empty subsets S   *)
(* of nodes such that any two nodes in the set are connected by a path that *)
(* only visits nodes in S. A graph is strongly connected if and only if it  *)
(* has precisely one connected component containing all nodes.              *)
(****************************************************************************)
ConnectedComponents(G) == 
    LET IsCC(S) == /\ S # {}
                   /\ \A m,n \in S : \E p \in Seq(S) : 
                         /\ p # << >> 
                         /\ p[1] = m /\ p[Len(p)] = n 
                         /\ \A i \in 1 .. Len(p)-1 : {p[i], p[i+1]} \in G.edge
    IN  { S \in SUBSET G.node : 
            /\ IsCC(S)
            /\ \A T \in SUBSET G.node : S \subseteq T /\ S # T => ~ IsCC(T)
        }

\* Observe that the possible alternative definition
\* "Cardinality(ConnectedComponents(G)) = 1" makes sense only if the
\* set of connected components is finite, and this need not be the case
\* in general.
IsStronglyConnected(G) == ConnectedComponents(G) = {G.node}

-----------------------------------------------------------------------------
(****************************************************************************)
(* The set of all possible undirected graphs whose node set is S.           *)
(*                                                                          *)
(* Example:                                                                 *)
(*   UndirectedGraphs({1, 2}) = {                                           *)
(*     [node |-> {1, 2}, edge |-> {}],                                      *)
(*     [node |-> {1, 2}, edge |-> {{1}}],                                   *)
(*     [node |-> {1, 2}, edge |-> {{2}}],                                   *)
(*     [node |-> {1, 2}, edge |-> {{1,2}}],                                 *)
(*     [node |-> {1, 2}, edge |-> {{1}, {1,2}}],                            *)
(*     [node |-> {1, 2}, edge |-> {{2}, {1,2}}],                            *)
(*     [node |-> {1, 2}, edge |-> {{1}, {2}, {1,2}}],                       *)
(*   }                                                                      *)
(****************************************************************************)
UndirectedGraphs(S) == [node: {S}, edge: SUBSET { {s, t} : <<s,t>> \in S \X S }]
=============================================================================
"""#,
  "VectorClocks": #"""
---------------------------- MODULE VectorClocks -------------------------------
EXTENDS Naturals, Sequences, Functions

LOCAL concurrent(v1, v2) ==
    \E i,j \in DOMAIN v1: i # j /\ v1[i] < v2[i] /\ v1[j] > v2[j]

LOCAL happenedBefore(v1, v2) ==
    \* A vector clock v1 is said to happen before v2 if for all nodes, 
     \*  x[n] <= y[n]  , and there exists at least one node such that
     \*  x[h] < y[h].
    /\ \A i \in DOMAIN v1: v1[i] <= v2[i]
    /\ \E i \in DOMAIN v1: v1[i]  < v2[i]

IsCausalOrder(log, clock(_)) ==
    \A i \in 1..Len(log) :
        \A j \in 1..(i - 1) :
            \* Align the vector clocks to the same domain (mapping
             \* missing values to 0).  A node gradually learns about
             \* other nodes, so its clock domain expands over time.
            LET Fill(c, D) == 
                    [ d \in D |-> IF d \in DOMAIN c THEN c[d] ELSE 0 ]
                D   == DOMAIN clock(log[i]) \cup DOMAIN clock(log[j])
                vci == Fill(clock(log[i]), D)
                vcj == Fill(clock(log[j]), D)
            IN happenedBefore(vcj, vci) \/ concurrent(vcj, vci)

CausalOrder(log, clock(_), node(_), domain(_)) ==
    (*
        Sort the provided log by the vector clock values indicated on each line
        of the log. This operator cannot accommodate "hidden" events, meaning
        events that are excluded from the log. The vector clocks must be
        continuous without any gaps.
        
        The predicates clock, node, and domain equals the vector clock from
        a log entry, the node's clock value, and the clock's domain, i.e., the
        nodes for which the clock has values.
        
        Imagine a log containing lines such as:
        
          [pkt |-> 
            [vc |-> 
              [1 |-> 20, 
               0 |-> 10,
               3 |-> 16, 
               7 |-> 21, 
               4 |-> 10, 
               6 |-> 21]],
           node |-> 5,
       ...
        ]
     
     CausalOrder(log, 
            LAMBDA line: line.pkt.vc,
            LAMBDA line: line.node,
            LAMBDA vc : DOMAIN vc)
    *)
    CHOOSE newlog \in 
        { f \in 
            [ 1..Len(log) -> Range(log)] : 
                Range(f) = Range(log) } : 
                    IsCausalOrder(newlog, clock)

===============================================================================
"""#,
  ]
}
