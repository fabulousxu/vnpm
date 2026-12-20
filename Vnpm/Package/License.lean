import Vnpm.Package.LicenseData

namespace Vnpm.Package.License

inductive State where
  | operand | license | plus | exception | complete
  deriving Repr, DecidableEq

def State.closed : State → Bool
  | .operand | .exception => false
  | _ => true

def State.step (state : State) (depth : Nat) (token : String) : Option (State × Nat) := do
  match state, token with
  | .operand, "(" => return (.operand, depth + 1)
  | .operand, name =>
    guard (identifiers.contains name)
    return (.license, depth)
  | .exception, name =>
    guard (exceptions.contains name)
    return (.complete, depth)
  | .license, "+" => return (.plus, depth)
  | .license, "WITH" | .plus, "WITH" => return (.exception, depth)
  | _, "AND" | _, "OR" => return (.operand, depth)
  | _, ")" =>
    guard (depth != 0)
    return (.complete, depth - 1)
  | _, _ => none

private def next (raw : String) : Option (String × String) := do
  let input := (raw.dropWhile (· == ' ')).toString
  let upper := (input.take 4).toString.toUpper
  if let some op := ["WITH", "AND", "OR", "(", ")", "+"].find? (upper.startsWith ·) then
    guard (op != "+" || raw == input)
    return (op, (input.drop op.length).toString)
  let word := (input.takeWhile (fun c => c.isAlphanum || c == '-' || c == '.')).toString
  guard (!word.isEmpty)
  return (word, (input.drop word.length).toString)

/-- Each token consumes at least one character. For validity, AND/OR precedence
    does not affect acceptance, so only open parentheses and the last atom matter. -/
def scan (input : String) (state : State) (depth : Nat) : Nat → Bool
  | 0 => false
  | fuel + 1 => Id.run do
    if (input.dropWhile (· == ' ')).isEmpty then return depth == 0 && state.closed
    let some (token, rest) := next input | return false
    let some (s, level) := state.step depth token | return false
    return scan rest s level fuel

def expression (text : String) : Bool := scan text .operand 0 (text.length + 1)

def valid (text : String) : Bool :=
  ["UNLICENSED", "UNLICENCED"].contains text ||
    ["SEE LICENSE IN ", "SEE LICENCE IN "].any (fun lead =>
      text.startsWith lead && (text.drop lead.length).toString.toList.head?.any
        (fun c => !"\n\r\u2028\u2029".contains c)) ||
    expression text

end Vnpm.Package.License
