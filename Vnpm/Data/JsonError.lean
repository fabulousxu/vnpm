import Vnpm.Data.JsonContext

namespace Vnpm.JsonError

/-- Diagnostics only. An error in this scanner cannot turn failed JSON into
    accepted input. Positions in the report count JavaScript UTF-16 units. -/
inductive Failure where
  | endInput
  | unexpected (rest : List Char)
  | expected (message : String) (rest : List Char)

private def ws (c : Char) : Bool := [' ', '\t', '\n', '\r'].contains c

private def literal : List Char → List Char → Except Failure (List Char)
  | [], rest => .ok rest
  | _ :: _, [] => .error .endInput
  | c :: cs, x :: xs =>
    if c == x then literal cs xs else .error (.unexpected (x :: xs))

private def quoted (escaped : Bool) (digits : Nat) : List Char → Except Failure (List Char)
  | [] =>
    if digits > 0 then .error (.expected "Bad Unicode escape in JSON" [])
    else if escaped then .error .endInput else .error (.expected "Unterminated string in JSON" [])
  | c :: cs =>
    if digits > 0 then
      if c.isDigit || "abcdefABCDEF".contains c then quoted false (digits - 1) cs
      else .error (.expected "Bad Unicode escape in JSON" (c :: cs))
    else if escaped then
      if c == 'u' then quoted false 4 cs
      else if "\"\\/bfnrt".contains c then quoted false 0 cs
      else .error (.expected "Bad escaped character in JSON" (c :: cs))
    else if c == '"' then .ok cs
    else if c.toNat < 32 then .error (.expected "Bad control character in string literal in JSON" (c :: cs))
    else quoted (c == '\\') 0 cs

private def number (xs : List Char) : Except Failure (List Char) := do
  let mut input := if xs.head? == some '-' then xs.tail else xs
  if !input.head?.any Char.isDigit then throw (.expected "No number after minus sign in JSON" input)
  if input.head? == some '0' then
    input := input.tail
    if input.head?.any Char.isDigit then throw (.expected "Unexpected number in JSON" input)
  else input := input.dropWhile Char.isDigit
  if input.head? == some '.' then
    input := input.tail
    if !input.head?.any Char.isDigit then throw (.expected "Unterminated fractional number in JSON" input)
    input := input.dropWhile Char.isDigit
  if input.head?.any (fun c => c == 'e' || c == 'E') then
    input := input.tail
    if input.head?.any (fun c => c == '+' || c == '-') then input := input.tail
    if !input.head?.any Char.isDigit then throw (.expected "Exponent part is missing a number in JSON" input)
    input := input.dropWhile Char.isDigit
  return input

private inductive Expect where
  | key (emptyOK : Bool)
  | colon
  | value (emptyArrayOK : Bool)
  | more (array : Bool)

private def scan (input : List Char) (stack : List Expect) : Nat → Except Failure Unit
  | 0 => .error .endInput
  | fuel + 1 => do
    let chars := input.dropWhile ws
    let task :: rest := stack |
      if chars.isEmpty then return () else
        throw (.expected "Unexpected non-whitespace character after JSON" chars)
    let ch := chars.head?
    let tail := chars.tail
    match task with
    | .key emptyOK =>
      if emptyOK && ch == some '}' then return ← scan tail rest fuel
      if ch != some '"' then
        let msg := if emptyOK then "Expected property name or '}' in JSON"
          else "Expected double-quoted property name in JSON"
        throw (.expected msg chars)
      scan (← quoted false 0 tail) (.colon :: rest) fuel
    | .colon =>
      if ch != some ':' then throw (.expected "Expected ':' after property name in JSON" chars)
      scan tail (.value false :: .more false :: rest) fuel
    | .more array =>
      let close := if array then ']' else '}'
      if ch == some close then return ← scan tail rest fuel
      if ch != some ',' then
        let msg := if array then "Expected ',' or ']' after array element in JSON"
          else "Expected ',' or '}' after property value in JSON"
        throw (.expected msg chars)
      scan tail (if array then .value false :: task :: rest else .key false :: rest) fuel
    | .value emptyOK =>
      if emptyOK && ch == some ']' then return ← scan tail rest.tail fuel
      match ch with
      | none => throw .endInput
      | some '{' => scan tail (.key true :: rest) fuel
      | some '[' => scan tail (.value true :: .more true :: rest) fuel
      | some '"' => scan (← quoted false 0 tail) rest fuel
      | some 't' => scan (← literal "rue".toList tail) rest fuel
      | some 'f' => scan (← literal "alse".toList tail) rest fuel
      | some 'n' => scan (← literal "ull".toList tail) rest fuel
      | some c =>
        if c == '-' || c.isDigit then scan (← number chars) rest fuel
        else throw (.unexpected chars)

private def width (s : String) := (Utf16.units s).length

private def position (input : String) (i : Nat) : String :=
  let before := (input.take i).toString
  let lines := ((before.replace "\r\n" "\n").replace "\r" "\n").splitOn "\n"
  let column := width (lines.getLast?.getD "") + 1
  s!" at position {width before} (line {lines.length} column {column})"

private def format (input : String) (failure : Failure) (enhanced : Bool) : String := Id.run do
  let suffix := fun (i : Option Nat) =>
    if !enhanced then ""
    else if input.isEmpty then " while parsing empty string"
    else " while parsing " ++ match i with
      | some pos => JsonContext.context input pos 20 true
      | none => "'" ++ JsonContext.render false ((Utf16.units input).take 40) ++ "'"
  match failure with
  | .endInput => return "Unexpected end of JSON input" ++ suffix (some (width input - 1))
  | .expected msg rest =>
    let i := input.length - rest.length
    return msg ++ position input i ++ suffix (some (width (input.take i).toString))
  | .unexpected rest =>
    let i := input.length - rest.length
    let c := rest.headD ' '
    if c.isDigit || c == '"' then
      let kind := if c.isDigit then "number" else "string"
      return s!"Unexpected {kind} in JSON" ++ position input i ++ suffix (some (width (input.take i).toString))
    let special := ["undefined", "Infinity", "NaN", "[object Object]"].contains input
    let token := JsonContext.token c enhanced
    let lead := if special then "" else "Unexpected token " ++ token ++ ", "
    return lead ++ JsonContext.context input (width (input.take i).toString) 10 false ++ " is not valid JSON" ++ suffix none

def describe (text : String) (enhanced := true) : String :=
  let input := if enhanced then (text.dropPrefix "\uFEFF").toString else text
  match scan input.toList [.value false] (input.length + 1) with
  | .error failure => format input failure enhanced
  | .ok () => "JSON input exceeds parser limits"

/-- Original syntax diagnostic and offset retained by json-parse-even-better-errors.
    Count UTF-16 units and do not try to infer an offset from quoted contents. -/
def original (text : String) : Nat × String := Id.run do
  let s := (text.dropPrefix "\uFEFF").toString
  let .error err := scan s.toList [.value false] (s.length + 1) |
    return (0, "JSON input exceeds parser limits")
  let pos := match err with
    | .endInput => width s - 1
    | .expected _ rest => width (s.take (s.length - rest.length)).toString
    | .unexpected rest =>
      let c := rest.headD ' '
      if c.isDigit || c == '"' then width (s.take (s.length - rest.length)).toString else 0
  return (pos, format s err false)

end Vnpm.JsonError
