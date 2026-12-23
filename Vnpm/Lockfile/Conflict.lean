import Vnpm.Data.Object
import Vnpm.Data.JsonError
import Vnpm.Package.Format
import Vnpm.Data.Inspect

namespace Vnpm.Lockfile.Conflict

inductive Region where
  | common | base | ours | theirs
  deriving Repr, DecidableEq

structure Parts where
  region : Region := .common
  base : String := ""
  ours : String := ""
  theirs : String := ""

def Parts.line (p : Parts) (s : String) : Parts :=
  if s.contains "|||||||" then { p with region := .base }
  else if s.contains "<<<<<<<" then { p with region := .ours }
  else if s.contains "=======" then { p with region := .theirs }
  else if s.contains ">>>>>>>" then { p with region := .common }
  else
    { p with
      base := if p.region == .common || p.region == .base then p.base ++ s else p.base
      ours := if p.region == .common || p.region == .ours then p.ours ++ s else p.ours
      theirs := if p.region == .common || p.region == .theirs then p.theirs ++ s else p.theirs }

def split (text : String) : Parts :=
  ((text.replace "\r" "\n").splitOn "\n").foldl Parts.line {}

def protectedKeys := ["constructor", "__defineGetter__", "__defineSetter__", "hasOwnProperty",
  "__lookupGetter__", "__lookupSetter__", "isPrototypeOf", "propertyIsEnumerable", "toString",
  "valueOf", "__proto__", "toLocaleString"]

def keep (ours : Json) (key : String) : Bool :=
  protectedKeys.contains key || (ours.get? key).isSome

private def commonPrefix (a b : List Json) : Nat :=
  ((a.zip b).takeWhile fun (x, y) => Inspect.asString x == Inspect.asString y).length

def trimRight (old ours : List Json) : Bool :=
  if old.length ≤ ours.length then true else
    let n := old.length - ours.length
    let pairs := (List.range ours.length).reverse.map (· + 1)
    let suffix := (pairs.takeWhile fun i =>
      (old[i + n]?.map Inspect.asString) == (ours[i]?.map Inspect.asString)).length
    commonPrefix old ours ≥ suffix

/-- Apply changes from base to ours on top of theirs. Depth is bounded by
    the input parser. The other side retains keys that neither change nor disappear. -/
def merge (base ours theirs : Json) : Nat → Except String Json
  | 0 => .error "conflict exceeds JSON nesting limit"
  | n + 1 => do
    if base == ours then return theirs
    match base, ours, theirs with
    | .obj original, .obj edits, .obj current =>
      let mut out := Json.obj (current.filter fun (key, _) =>
        (original.lookup key).isNone || keep ours key)
      for (key, value) in edits do
        if protectedKeys.contains key then continue
        match original.lookup key with
        | none => out := out.set key value
        | some old =>
          if old != value then
            let new ← merge old value (out.get key) n
            out := out.set key new
      return Json.object out.fields
    | .arr original, .arr edits, .arr current =>
      let diff := original.length - edits.length
      let right := trimRight original edits
      let old := if right then original else original.drop diff
      let mut out := if !right then current.drop diff else if diff == 0 then current
        else current.take edits.length ++ current.drop original.length
      for (value, i) in edits.zipIdx do
        if old[i]? == some value then continue
        let value ← match old[i]? with
          | none => pure value
          | some prev => merge prev value (out[i]?.getD .null) n
        if i < out.length then out := out.set i value
        else out := out ++ List.replicate (i - out.length) .null ++ [value]
      return .arr out
    | _, _, _ => return ours

def readJson (raw : String) : Except String Json :=
  (Json.parseFile raw).mapError (fun _ => JsonError.describe raw)

def hasConflict (text : String) :=
  text.contains "<<<<<<<" && text.contains "=======" && text.contains ">>>>>>>"

def decode (text : String) : Except String (Json × Package.Layout) := do
  if !hasConflict text then
    return (← readJson text, Package.layout text)
  let parts := split (text.dropPrefix "\uFEFF").toString
  let base ← readJson parts.base
  let ours ← readJson parts.ours
  let theirs ← readJson parts.theirs
  return (← merge base ours theirs 1025, Package.layout parts.theirs)

end Vnpm.Lockfile.Conflict
