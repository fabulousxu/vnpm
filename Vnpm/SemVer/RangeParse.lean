import Vnpm.SemVer.RangeSyntax
import Std.Data.HashSet

namespace Vnpm.SemVer.Range

open Syntax

private def spaces (text : String) : String :=
  let mapped := text.map fun c => if whitespace c then ' ' else c
  String.intercalate " " ((mapped.splitOn " ").filter (!·.isEmpty))

/-- Strip each valid build suffix before splitting terms, as the bundled
    Range parser does, even in a partial version or a hyphen expression. -/
private def stripBuild (text : String) : String := Id.run do
  let first :: rest := text.splitOn "+" | return text
  let mut result := first
  for tail in rest do
    let chunk := (tail.takeWhile fun c => c.isAlphanum || c == '-' || c == '.').toString
    let ids := (chunk.splitOn ".").takeWhile (!·.isEmpty)
    if ids.isEmpty then result := result ++ "+" ++ tail
    else
      let n := (String.intercalate "." ids).length
      result := result ++ (tail.drop n).toString
  return result

private def stripStar (text : String) : String := Id.run do
  let first :: second :: rest := text.splitOn "*" | return text
  let left := (first.dropSuffix "=").toString
  let left := if left.endsWith "<" || left.endsWith ">" then (left.dropEnd 1).toString else left
  return left ++ String.intercalate "*" (second :: rest)

private def attach (ops : List String) : List String → List String
  | [] => []
  | [a] => [a]
  | a :: b :: rest =>
    if ops.contains a then
      (a ++ b) :: attach ops rest
    else a :: attach ops (b :: rest)

def tokens (text : String) (loose includePre : Bool) : List String := Id.run do
  let raw := trim (stripBuild text)
  let raw := match raw.splitOn " - " with
    | [a, b] => match hyphen a b loose includePre with
      | some terms => trim (String.intercalate " " terms)
      | none => raw
    | _ => raw
  let parts := attach ["<", ">", "<=", ">=", "=", "~>"] (raw.splitOn " ")
  let parts := attach ["^", "~"] parts
  let terms := (parts.flatMap (expand · loose includePre)).map stripStar
  -- The upstream expansion is joined with spaces and split on whitespace
  -- runs. Only leading/trailing wildcards can leave empty tokens here.
  let nonempty := terms.filter (!·.isEmpty)
  return if terms.head? == some "" || terms.getLast? == some "" then "" :: nonempty else nonempty

def nullSet : Comparator := ⟨.lt, { major := 0, minor := 0, patch := 0, pre := ["0"] }⟩

private def anyToken (includePre : Bool) (s : String) : Bool :=
  s.isEmpty || s == (if includePre then ">=0.0.0-0" else ">=0.0.0")

/-- A loose parse discards tokens outside the comparator grammar. A number
    outside the safe range is a constructor error even in loose mode. -/
private def rejectedByConstructor (raw : String) : Bool :=
  match readPartial raw true with
  | none => false
  | some v => !wild v.major && !wild v.minor && !wild v.patch

private def alternative (text : String) (loose includePre : Bool) :
    Option (Option (List Comparator)) := do
  let mut seen : Std.HashSet String := {}
  let mut any := false
  let mut comps := []
  for literal in tokens text loose includePre do
    if anyToken includePre literal then
      any := true
      continue
    let (op, raw) := splitOp literal
    let some target := SemVer.parse raw loose |
      if !loose || rejectedByConstructor raw then return ← none
      continue
    let comp : Comparator := ⟨op, target⟩
    let key := comp.format
    if !seen.contains key then
      seen := seen.insert key
      comps := comp :: comps
  if comps.contains nullSet then return some [nullSet]
  if !any && comps.isEmpty then return none
  return some comps.reverse

def simplify (alternatives : List (List Comparator)) : List (List Comparator) :=
  let live := alternatives.filter (· != [nullSet])
  if live.isEmpty then alternatives.take 1
  else if live.contains [] then [[]]
  else live

def parse (text : String) (loose := false) (includePre := false) : Option Range := do
  let raw := spaces text
  let sets ← (raw.splitOn "||").mapM fun branch => alternative (trim branch) loose includePre
  let alternatives := simplify (sets.filterMap id)
  guard (!alternatives.isEmpty)
  return { alternatives, loose, includePre }

def valid (text : String) (loose := false) (includePre := false) : Option String := do
  let r ← parse text loose includePre
  return if r.format.isEmpty then "*" else r.format

end Vnpm.SemVer.Range
