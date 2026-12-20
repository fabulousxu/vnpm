namespace Vnpm.Glob

/-- Wildcards over one path component. Group alternatives are literal strings. -/
inductive Token where
  | literal (c : Char)
  | one
  | star
  | charset (negated : Bool) (chars : List Char)
  | choice (words : List (List Char))
  deriving Repr, BEq

private def group (special : Char) (rest : List Char) : Option (Token × Nat) := do
  let (close, sep) := if special == '{' then ('}', ',') else (')', '|')
  let content := rest.takeWhile (· != close)
  guard (content.length < rest.length)
  let words := content.splitOn sep
  guard (special != '{' || words.length > 1)
  return (.choice (if special == '?' then [] :: words else words), content.length + 1)

def tokenize : List Char → List Token
  | [] => []
  | '\\' :: c :: rest => .literal c :: tokenize rest
  | '[' :: rest =>
    let cs := rest.takeWhile (· != ']')
    if !cs.isEmpty && cs.length < rest.length then
      let neg := cs.head? == some '!' || cs.head? == some '^'
      .charset neg (if neg then cs.tail else cs) :: tokenize (rest.drop (cs.length + 1))
    else .literal '[' :: tokenize rest
  | '{' :: rest =>
    match group '{' rest with
    | some (t, n) => t :: tokenize (rest.drop n)
    | none => .literal '{' :: tokenize rest
  | c :: rest =>
    if (c == '?' || c == '@') && rest.head? == some '(' then
      match group c rest.tail with
      | some (t, n) => t :: tokenize (rest.drop (n + 1))
      | none => (if c == '?' then .one else .literal c) :: tokenize rest
    else if c == '*' then .star :: tokenize rest
    else if c == '?' then .one :: tokenize rest
    else .literal c :: tokenize rest
termination_by xs => xs.length
decreasing_by all_goals simp <;> omega

private def inClass (c : Char) : List Char → Bool
  | lo :: '-' :: hi :: rest => (lo ≤ c && c ≤ hi) || inClass c rest
  | x :: rest => c == x || inClass c rest
  | [] => false

private def suffixes : List Char → List (List Char)
  | [] => [[]]
  | c :: cs => (c :: cs) :: suffixes cs

private def advance (token : Token) (input : List Char) : List (List Char) :=
  match token, input with
  | .star, _ => suffixes input
  | .choice words, _ =>
    words.filterMap fun word =>
      if word.isPrefixOf input then some (input.drop word.length) else none
  | .one, _ :: rest => [rest]
  | .literal a, b :: rest => if a == b then [rest] else []
  | .charset neg cs, b :: rest => if inClass b cs != neg then [rest] else []
  | _, _ => []

/-- Track distinct suffixes rather than recursively backtracking at wildcards. -/
def accepts (tokens : List Token) (input : List Char) : Bool :=
  let remaining := tokens.foldl (fun states t => (states.flatMap (advance t)).eraseDups) [input]
  remaining.contains []

def segment (pattern name : String) (dot := false) : Bool :=
  !name.contains '/' && (dot || !name.startsWith "." || pattern.startsWith ".") &&
    accepts (tokenize pattern.toList) name.toList

end Vnpm.Glob
