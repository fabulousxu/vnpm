import Vnpm.Data.FilePattern

namespace Vnpm.Workspaces.Pattern

open Registry.NameSegment

/-- Collapse runs of slashes, keeping the first and last empty components.
    They distinguish anchored paths and trailing directory separators. -/
def split (s : String) : List String :=
  if s.isEmpty then [""] else
    (if s.startsWith "/" then [""] else []) ++ FilePattern.parts s ++
      (if s.endsWith "/" then [""] else [])

def push (parts : List String) (part : String) : List String :=
  match part, parts with
  | "**", "**" :: _ => parts
  | "..", prior :: rest =>
    if ["", ".", "..", "**"].contains prior then part :: parts else rest
  | _, _ => part :: parts

def normalize (s : String) : List String :=
  let parts := ((split s).foldl push []).reverse
  if parts.isEmpty then [""] else parts

inductive Part where
  | recursive
  | literal (name : String)
  | tokens (items : List Token)
  | group (expr : ExtGlob.Expr)
  deriving BEq, Repr

def parsePart (s : String) : Part := Id.run do
  if s == "**" then return .recursive
  if let some e := ExtGlob.parse s then return .group e
  if !s.toList.any (fun c => "*?[\\".contains c) then return .literal s
  let tokens := Registry.NameSegment.compile s
  if let some cs := tokens.mapM (fun t => match t with | .literal c => some c | _ => none) then
    return .literal (String.ofList cs)
  return .tokens tokens

/-- A leading dot has to be explicit in the branch that consumes it.
    This is distinct from enabling dot files throughout a traversal. -/
def dotted : ExtGlob.Expr → Option ExtGlob.Expr
  | .atom (.literal '.') => some (.atom (.literal '.'))
  | .seq a b => (dotted a).map (.seq · b)
  | .alt a b =>
    match dotted a, dotted b with
    | some left, some right => some (.alt left right)
    | left, right => left.or right
  | .many _ a => (dotted a).map (fun body => .seq body (.many false a))
  | _ => none

/-- A bare star used as a whole alternative consumes at least one
    character. A star in a sequence can still be empty. -/
def nullable : ExtGlob.Expr → Bool
  | .atom .star => false
  | .alt a b => nullable a || nullable b
  | .many required body => !required || nullable body
  | expr => ExtGlob.accepts expr ""

/-- An optional initial group may be skipped before the following
    expression starts. That suffix is compiled as an interior segment. -/
def skipGroup (name : String) : ExtGlob.Expr → Bool
  | .seq a b =>
    match a with
    | .alt .empty _ | .many false _ => ExtGlob.accepts b name
    | _ => false
  | _ => false

def visible (s : String) : Bool := !s.startsWith "."

def Part.accepts (name : String) : Part → Bool
  | .recursive => visible name
  | .literal s => s == name
  | .tokens ts =>
    !name.isEmpty && name != "." && name != ".." &&
      (visible name || ts.head? == some (.literal '.')) && matchesTokens ts name
  | .group expr =>
    if name.isEmpty then nullable expr
    else if visible name then ExtGlob.accepts expr name
    else skipGroup name expr ||
      (name != "." && name != ".." && (dotted expr).any (ExtGlob.accepts · name))

abbrev State := List Part

/-- A final globstar must consume at least one component. When there is
    another component after it, the zero-length transition is available. -/
def advanceWith (accept : String → Part → Bool) (name : String) : State → List State
  | [] => []
  | .recursive :: rest =>
    (if accept name .recursive then [.recursive :: rest, rest] else []) ++ advanceWith accept name rest
  | p :: rest => if accept name p then [rest] else []

abbrev advance := advanceWith Part.accepts

def step (states : List State) (name : String) : List State :=
  (states.flatMap (advance name)).eraseDups

def compile (s : String) : List State :=
  (FilePattern.alternatives s).map (fun raw => (normalize raw).map parsePart)

def full (states : List State) (target : String) : Bool :=
  let parts := split target
  (parts.foldl step states).contains [] ||
    (target.endsWith "/" && (parts.dropLast.foldl step states).contains [])

def test (pattern : String) : String → Bool :=
  if pattern.startsWith "#" then fun _ => false
  else if pattern.isEmpty then String.isEmpty
  else
    let bangs := (pattern.takeWhile (· == '!')).toString.length
    let states := compile (pattern.drop bangs).toString
    let negate := bangs % 2 == 1
    fun target => negate != full states target

end Vnpm.Workspaces.Pattern
