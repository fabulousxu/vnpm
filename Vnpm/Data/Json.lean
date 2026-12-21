import Vnpm.Data.Decimal
import Vnpm.Data.Escape
import Std.Data.HashMap

namespace Vnpm

/-- Ordered JSON for manifests, lockfiles and npm's observable object iteration order. -/
inductive Json where
  | null
  | bool (value : Bool)
  | num (value : Decimal)
  | str (value : String)
  | arr (items : List Json)
  | obj (items : List (String × Json))
  deriving Repr, BEq, Inhabited

namespace Json

abbrev Fields := List (String × Json)

def fields : Json → Fields
  | .obj items => items
  | _ => []

def items : Json → List Json
  | .arr xs => xs
  | _ => []

def string? : Json → Option String
  | .str s => some s
  | _ => none

def get? (j : Json) (key : String) : Option Json :=
  j.fields.lookup key

def get (j : Json) (key : String) (fallback : Json := .null) : Json :=
  (j.get? key).getD fallback

def text (j : Json) (key : String) (fallback := "") : String :=
  ((j.get key).string?).getD fallback

def put (key : String) (value : Json) : Fields → Fields
  | [] => [(key, value)]
  | (k, v) :: rest =>
    if key == k then (key, value) :: rest else (k, v) :: put key value rest

/-- JavaScript array indices are canonical unsigned decimals below 2³²−1. -/
def index? (key : String) : Option Nat := do
  guard (key.length ≤ 10)
  let n ← key.toNat?
  guard (n < 4294967295 && toString n == key)
  return n

/-- Duplicate keys keep their first position and last value. Integer keys precede all
    other keys in increasing order, as in Object.keys(JSON.parse(...)). -/
def object (pairs : Fields) : Json := Id.run do
  let mut values : Std.HashMap String Json := {}
  let mut indices := []
  let mut names := []
  for (key, value) in pairs do
    if !values.contains key then
      if let some index := index? key then indices := (index, key) :: indices
      else names := key :: names
    values := values.insert key value
  let keys := ((indices.mergeSort (fun a b => a.1 <= b.1)).map Prod.snd) ++ names.reverse
  return .obj (keys.map fun key => (key, values.getD key .null))

section Parse
open Std.Internal.Parsec Std.Internal.Parsec.String

private def commaList (endChar : Char) (elem : Parser α) : Parser (List α) := do
  ws
  if (← peek!) == endChar then
    skip
    return []
  let first ← elem
  let rest ← many (pchar ',' *> ws *> elem)
  let _ ← pchar endChar
  return first :: rest.toList

private def pair (value : Parser Json) : Parser (String × Json) := do
  let key ← Escape.quoted
  ws
  let _ ← pchar ':'
  ws
  return (key, ← value)

private def scalar : Parser Json := do
  let value : Json ← match ← peek! with
    | '"' => Json.str <$> Escape.quoted
    | 't' => skipString "true" *> pure (.bool true)
    | 'f' => skipString "false" *> pure (.bool false)
    | 'n' => skipString "null" *> pure .null
    | _ => Json.num <$> Decimal.number
  ws
  return value

private def readValue : Nat → Parser Json
  | 0 => scalar
  | depth + 1 => do
    let c ← peek!
    if c == '{' then
      skip
      let entries ← commaList '}' (pair (readValue depth))
      ws
      return object entries
    if c == '[' then
      skip
      let entries ← commaList ']' (readValue depth)
      ws
      return .arr entries
    scalar

def parse (text : String) (maxDepth : Nat := 1024) : Except String Json :=
  Parser.run (ws *> readValue maxDepth <* eof) text

end Parse

def parseFile (text : String) : Except String Json :=
  parse (if text.startsWith "\uFEFF" then (text.drop 1).toString else text)

private def hex (n : Nat) : Char :=
  Char.ofNat (if n < 10 then 48 + n else 87 + n)

def quote (s : String) : String := Id.run do
  let mut out := "\""
  for ch in s.toList do
    out := match ch with
      | '"' => out ++ "\\\""
      | '\\' => out ++ "\\\\"
      | '\x08' => out ++ "\\b"
      | '\x0c' => out ++ "\\f"
      | '\n' => out ++ "\\n"
      | '\r' => out ++ "\\r"
      | '\t' => out ++ "\\t"
      | c => if c.toNat < 32 then
          ((out ++ "\\u00").push (hex (c.toNat / 16))).push (hex (c.toNat % 16))
        else out.push c
  return out.push '"'

private def group (start stop indent pad : String) (rows : List String) : String :=
  if rows.isEmpty then start ++ stop
  else if indent.isEmpty then start ++ String.intercalate "," rows ++ stop
  else
    let sep := "\n" ++ pad ++ indent
    start ++ sep ++ String.intercalate ("," ++ sep) rows ++ "\n" ++ pad ++ stop

def render (j : Json) (indent := "") (pad := "") : String :=
  match j with
  | .null => "null"
  | .bool b => toString b
  | .num n => toString n
  | .str s => quote s
  | .arr xs => group "[" "]" indent pad (xs.map fun x => x.render indent (pad ++ indent))
  | .obj pairs =>
    let colon := if indent.isEmpty then ":" else ": "
    group "{" "}" indent pad (pairs.map fun p =>
      quote p.1 ++ colon ++ p.2.render indent (pad ++ indent))
termination_by sizeOf j
decreasing_by
  · decreasing_tactic
  · rename_i hp
    have h := List.sizeOf_lt_of_mem hp
    cases p
    simp_all
    omega

end Json
end Vnpm
