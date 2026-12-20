import Std.Data.HashSet

namespace Vnpm.Pattern

inductive Atom where
  | literal (value : Char)
  | range (lo hi : Char)
  | word | space | digit | any
  deriving Repr

def word (c : Char) := c.isAlphanum || c == '_'

def Atom.accepts (c : Char) : Atom → Bool
  | .literal v => c == v
  | .range a b => a <= c && c <= b
  | .word => Pattern.word c
  | .space => c.isWhitespace
  | .digit => c.isDigit
  | .any => !['\n', '\r', '\u2028', '\u2029'].contains c

def escaped : Char → Atom
  | 'w' => .word
  | 's' => .space
  | 'd' => .digit
  | 't' => .literal '\t'
  | 'r' => .literal '\r'
  | 'n' => .literal '\n'
  | c => .literal c

inductive Expr where
  | chars (negate : Bool) (atoms : List Atom)
  | start | stop | boundary | empty
  | seq (a b : Expr)
  | alt (a b : Expr)
  | repeat (a : Expr) (lo : Nat) (hi : Option Nat)
  deriving Repr

structure Frame where
  alternatives : Option Expr := none
  pieces : List Expr := []
  quantified : Bool := false

def Frame.branch (f : Frame) := f.pieces.foldl (fun rest e => Expr.seq e rest) .empty

def Frame.finish (f : Frame) := match f.alternatives with
  | some a => Expr.alt a f.branch
  | none => f.branch

def Frame.push (f : Frame) (e : Expr) : Frame :=
  {f with pieces := e :: f.pieces, quantified := false}

def bounds (cs : List Char) : Option (Nat × Option Nat × Nat) := do
  let inner := cs.takeWhile (· != '}')
  guard (inner.length < cs.length)
  let rest := inner.length + 1
  match (String.ofList inner).splitOn "," with
  | [n] => return (← n.toNat?, some (← n.toNat?), rest)
  | [n, ""] => return (← n.toNat?, none, rest)
  | [a, b] => return (← a.toNat?, some (← b.toNat?), rest)
  | _ => none

def quantify (f : Frame) (lo : Nat) (hi : Option Nat) : Except String Frame := do
  let e :: pieces := f.pieces | throw "Nothing to repeat"
  if f.quantified then throw "Nothing to repeat"
  if hi.any (· < lo) then throw "numbers out of order in {} quantifier"
  return {f with pieces := .repeat e lo hi :: pieces, quantified := true}

def classAtoms : List Char → Except String (List Atom)
  | [] => .ok []
  | '\\' :: c :: xs => do return escaped c :: (← classAtoms xs)
  | a :: '-' :: b :: xs => do
    if a > b then throw "Range out of order in character class"
    return .range a b :: (← classAtoms xs)
  | c :: xs => do return .literal c :: (← classAtoms xs)

private def parseAux (f : Frame) (stack : List Frame) (rest : List Char) : Except String Expr := do
  match rest with
  | [] =>
    if !stack.isEmpty then throw "Unterminated group"
    return f.finish
  | '(' :: '?' :: ':' :: xs | '(' :: xs => parseAux {} (f :: stack) xs
  | ')' :: xs =>
    let prev :: frames := stack | throw "Unmatched ')'"
    parseAux (prev.push f.finish) frames xs
  | '|' :: xs => parseAux {alternatives := some f.finish} stack xs
  | '[' :: xs =>
    let group := xs.takeWhile (· != ']')
    if group.length == xs.length then throw "Unterminated character class"
    let negated := group.head? == some '^'
    let atoms ← classAtoms (if negated then group.drop 1 else group)
    parseAux (f.push (.chars negated atoms)) stack (xs.drop (group.length + 1))
  | '\\' :: c :: xs =>
    let item := if c == 'b' then Expr.boundary else Expr.chars false [escaped c]
    parseAux (f.push item) stack xs
  | ['\\'] => throw "\\ at end of pattern"
  | '{' :: xs =>
    if let some (lo, hi, n) := bounds xs then
      let next ← quantify f lo hi
      parseAux next stack (xs.drop n)
    else parseAux (f.push (.chars false [.literal '{'])) stack xs
  | c :: xs =>
    if ['+', '?', '*'].contains c then
      if c == '?' && f.quantified then parseAux f stack xs
      else
        let next ← quantify f (if c == '+' then 1 else 0) (if c == '?' then some 1 else none)
        parseAux next stack xs
    else
      let item := match c with
        | '^' => Expr.start
        | '$' => Expr.stop
        | '.' => Expr.chars false [.any]
        | v => Expr.chars false [.literal v]
      parseAux (f.push item) stack xs
termination_by rest.length
decreasing_by all_goals simp <;> omega

def parse (raw : String) : Except String Expr :=
  (parseAux {} [] raw.toList).mapError fun msg => "Invalid regular expression: /" ++ raw ++ "/: " ++ msg

/-- A finite frontier of positions rules out backtracking loops for nullable
    repetitions. At most one new position per input boundary need be visited. -/
def closure (limit : Nat) (step : List Nat → List Nat) (initial : List Nat) : List Nat := Id.run do
  let mut seen := Std.HashSet.ofList initial
  let mut frontier := initial
  for _ in [:limit] do
    let next := (step frontier).filter (!seen.contains ·)
    if next.isEmpty then break
    seen := seen.insertMany next
    frontier := next
  return seen.toList

def advance (chars : Array Char) (positions : List Nat) : Expr → List Nat
  | .empty => positions
  | .start => positions.filter (· == 0)
  | .stop => positions.filter (· == chars.size)
  | .boundary => positions.filter fun i =>
    let prev := i != 0 && chars[i-1]?.any word
    prev != chars[i]?.any word
  | .chars negate atoms => positions.filterMap fun i => do
    let c ← chars[i]?
    guard (atoms.any (Atom.accepts c) != negate)
    return i+1
  | .seq a b => advance chars (advance chars positions a) b
  | .alt a b => (Std.HashSet.ofList (advance chars positions a ++ advance chars positions b)).toList
  | .repeat e lo hi => Id.run do
    let mut current := positions
    for _ in [:min lo (chars.size+1)] do
      current := advance chars current e
      if current.isEmpty then return []
    let extra := hi.map (· - lo)
    return closure (min chars.size (extra.getD chars.size)) (fun xs => advance chars xs e) current

def test (expr : Expr) (text : String) : Bool :=
  let chars := text.toList.toArray
  !(advance chars (List.range (chars.size + 1)) expr).isEmpty

end Vnpm.Pattern
