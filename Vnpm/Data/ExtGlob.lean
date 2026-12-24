import Vnpm.Registry.NameSegment
import Std.Data.HashSet

namespace Vnpm.ExtGlob

open Registry.NameSegment

/-- One path segment. Groups never consume a directory separator. -/
inductive Expr where
  | empty
  | atom (tok : Token)
  | seq (first last : Expr)
  | alt (left right : Expr)
  | many (required : Bool) (body : Expr)
  | exclude (body : Expr)
  deriving BEq, Repr

def append (x y : Expr) : Expr :=
  match x, y with
  | .empty, _ => y
  | _, .empty => x
  | _, _ => .seq x y

structure Frame where
  body : Expr := .empty
  alternatives : Option Expr := none
  endsWithGroup : Bool := false

def Frame.push (f : Frame) (part : Expr) (isGroup := false) : Frame :=
  {f with body := append f.body part, endsWithGroup := isGroup}

def Frame.branch (f : Frame) : Expr :=
  match f.alternatives with
  | none => f.body
  | some prior => .alt prior f.body

/-- The pinned parser marks an exclusion with no final text as an
    empty exclusion. It matches one or more units, even if the last
    alternative was itself a group. Empty branches elsewhere can match
    zero units when the surrounding pattern has more text. -/
def close (op : Char) (f : Frame) (whole : Bool) : Expr :=
  if op == '!' && (f.endsWithGroup || f.body == .empty) then .seq (.atom .one) (.atom .star)
  else if whole && f.alternatives.isNone && f.body == .empty then
    append (append (.atom (.literal op)) (.atom (.literal '('))) (.atom (.literal ')'))
  else match op with
  | '?' => .alt .empty f.branch
  | '*' => .many false f.branch
  | '+' => .many true f.branch
  | '!' => .exclude f.branch
  | _ => f.branch

def plain : Expr → Bool
  | .empty | .atom _ => true
  | .seq a b => plain a && plain b
  | _ => false

def requireTail : Expr → Expr
  | .alt a b => .alt (requireTail a) (requireTail b)
  | body => if plain body then append body (.atom .one) else body

inductive Tail where
  | finish | stars | other
  deriving BEq

/-- minimatch gives a standalone star copied into a plain alternative of
    a leading negative group a nonempty lower bound. Other suffixes keep
    their ordinary meaning. -/
def decorate (first : Bool) (tail : Tail) : Expr → Expr
  | .seq a b =>
    let rest := if tail != .other && b == .atom .star then Tail.stars else .other
    .seq (decorate first rest a) (decorate false tail b)
  | .alt a b => .alt (decorate first tail a) (decorate first tail b)
  | .many required e => .many required (decorate first tail e)
  | .exclude e =>
    let body := decorate first tail e
    .exclude (if first && tail == .stars then requireTail body else body)
  | e => e

def extended (s : String) : Bool :=
  s.contains '(' && ["@(","+(","?(","*(","!("].any (fun part => s.contains part)

/-- Parse alternatives with a stack, preserving escaped metacharacters
    and complete bracket expressions. Unclosed groups use the ordinary
    wildcard parser for the segment. -/
def parse (s : String) : Option Expr := Id.run do
  if !extended s then return none
  let cs := s.toList.toArray
  let mut stack : List (Char × Frame) := []
  let mut f : Frame := {}
  let mut cursor := 0
  let mut found := false
  for c in cs, i in [:cs.size] do
    if i < cursor then continue
    if c == '[' then
      if let some (bracket,stop) := Registry.NameClass.bracket cs i then
        f := f.push (.atom (Token.ofBracket bracket))
        cursor := stop
        continue
    if c == '\\' then
      f := f.push (.atom (.literal (cs[i+1]?.getD '\\')))
      cursor := i+2
    else if "@+?*!".contains c && cs[i+1]? == some '(' then
      stack := (c,f) :: stack
      f := {}
      cursor := i+2
    else if c == '|' && !stack.isEmpty then
      f := {alternatives := some f.branch}
    else if c == ')' && !stack.isEmpty then
      let (op,parent) :: tail := stack | return none
      let whole := tail.isEmpty && parent.body == .empty && i+1 == cs.size
      f := parent.push (close op f whole) true
      stack := tail
      found := true
    else
      let token := if c == '*' then Token.star else if c == '?' then .one else .literal c
      f := f.push (.atom token)
  return if found && stack.isEmpty then some (decorate true .finish f.body) else none

def Expr.unicode : Expr → Bool
  | .empty => false
  | .atom tok => tok.unicode
  | .seq a b | .alt a b => a.unicode || b.unicode
  | .many _ a | .exclude a => a.unicode

def unique (xs : List Nat) : List Nat := (Std.HashSet.ofList xs).toList

/-- Advance backwards from accepting suffix positions. This makes the
    remaining suffix available when a negative group is evaluated. -/
def wildcard (size : Nat) (positions : List Nat) : List Nat :=
  match positions.min? with
  | none => []
  | some first => List.range' first (size + 1 - first)

def consume (unicode : Bool) (input : Array Nat) (positions : List Nat) : Token → List Nat
  | .literal c =>
    (units unicode (String.singleton c)).reverse.foldl (fun ps unit => next input ps (· == unit)) positions
  | .star => wildcard input.size positions
  | .one => next input positions (fun _ => true)
  | .group b => next input positions b.accepts

/-- Every new repetition starts from previously unseen boundaries. A
    nullable choice cannot keep a repetition alive indefinitely. -/
def visit (step : List Nat → List Nat) : Nat → List Nat → List Nat → List Nat
  | 0, seen, _ => seen
  | n+1, seen, frontier =>
    let known := Std.HashSet.ofList seen
    let fresh := (step frontier).filter (!known.contains ·)
    if fresh.isEmpty then seen else visit step n (fresh ++ seen) fresh

def repeatPositions (size : Nat) (step : List Nat → List Nat) (initial : List Nat) : List Nat :=
  visit step size initial initial

def negative (size : Nat) (positions blocked : List Nat) : List Nat :=
  let denied := Std.HashSet.ofList blocked
  (wildcard size positions).filter (!denied.contains ·)

/-- Within a repetition the next frontier changes, but an exclusion still
    tests its own alternatives with the suffix after the enclosing group. -/
def advance (unicode : Bool) (input : Array Nat) (positions suffix : List Nat) : Expr → List Nat
  | .empty => positions
  | .atom tok => consume unicode input positions tok
  | .seq a b =>
    let mid := advance unicode input positions suffix b
    let tail := if positions == suffix then mid else advance unicode input suffix suffix b
    advance unicode input mid tail a
  | .alt a b => unique (advance unicode input positions suffix a ++ advance unicode input positions suffix b)
  | .many required body =>
    let step := fun xs => advance unicode input xs suffix body
    repeatPositions input.size step (if required then step positions else positions)
  | .exclude body =>
    negative input.size positions (advance unicode input suffix suffix body)

def accepts (expr : Expr) (name : String) : Bool :=
  let unicode := expr.unicode
  let input := (units unicode name).reverse.toArray
  !name.contains '/' && (advance unicode input [0] [0] expr).contains input.size

end Vnpm.ExtGlob
