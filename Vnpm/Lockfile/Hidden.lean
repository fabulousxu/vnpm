import Vnpm.Lockfile.Load
import Std.Data.HashSet

namespace Vnpm.Lockfile.Hidden

open Package.Update

def tolerance : Int := 10

def container (loc : String) : Bool :=
  let base := (loc.splitOn "/").getLast?.getD ""
  base == "node_modules" || base.startsWith "@"

inductive Fact where
  | directory (loc : String) (modified : Int)
  | seen (loc : String)
  | failure (err : Error)
  deriving Repr, BEq

def Fact.problem (lockTime : Int) (listed : Std.HashSet String) : Fact → Option Error
  | .seen _ => none
  | .failure err => some err
  | .directory loc modified =>
    if modified > lockTime + tolerance then some ⟨"", "out of date, updated: " ++ loc⟩
    else if !container loc && !listed.contains loc then some ⟨"", "missing from lockfile: " ++ loc⟩
    else none

def Fact.location? : Fact → Option String
  | .directory loc _ | .seen loc => some loc
  | .failure _ => none

def listed (packages : Json) : Std.HashSet String :=
  .ofList (packages.fields.filterMap fun (loc, data) => if truthy data then some loc else none)

def missing (facts : List Fact) (locations : List String) : Option String :=
  let seen := Std.HashSet.ofList (facts.filterMap Fact.location?)
  locations.find? (!seen.contains ·)

def validate (lockTime : Int) (packages : Json) (facts : List Fact) : Option Error :=
  let names := listed packages
  match facts.findSome? (Fact.problem lockTime names) with
  | some e => some e
  | none =>
    (missing facts (packages.fields.map Prod.fst)).map fun loc =>
      ⟨"", "missing from node_modules: " ++ loc⟩

def store? (location : String) : Option String := do
  let marker := "/.store/"
  let parts := location.splitOn marker
  guard (parts.length > 1)
  let rest := parts.getLast?.getD ""
  let head :: _ :: _ := rest.splitOn "/node_modules/" | none
  guard (!head.isEmpty)
  return String.intercalate marker parts.dropLast ++ marker ++ head

structure Extra where
  marked : List String := []
  dirs : List String := []
  deriving Repr, BEq

def extra (packages : Json) : Extra := Id.run do
  let targets := Std.HashSet.ofList (packages.fields.filterMap fun (_, value) => do
    guard (truthy (value.get "link") && truthy (value.get "resolved"))
    return (value.text "resolved").replace "\\" "/")
  let mut marks := []
  let mut dirs := []
  for (loc, _) in packages.fields do
    if let some store := store? loc then
      marks := store :: marks
      dirs := (store ++ "/node_modules") :: dirs
    else
      let root := (loc.splitOn "/node_modules/").headD ""
      if !root.isEmpty && !(root.splitOn "/").contains "node_modules" && !targets.contains root then
        dirs := root :: dirs
  return ⟨marks, dirs.reverse.eraseDups⟩

def reject (input : Input) (err : Error) : Input :=
  { input with loaded := false, data := .obj [], loadingError := some err }

def check (input : Input) (lockTime : Int) (facts : List Fact) : Input :=
  match validate lockTime (input.data.get "packages") facts with
  | none => input
  | some err => reject input err

end Vnpm.Lockfile.Hidden
