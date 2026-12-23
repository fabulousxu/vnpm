import Vnpm.Data.Collate
import Vnpm.Lockfile.Load
import Vnpm.Config.Paths

namespace Vnpm.Lockfile

open Package.Update

def keyOrder := ["name", "version", "lockfileVersion", "resolved", "integrity", "requires",
  "packages", "dependencies"]

structure SortKey where
  object : Bool
  rank : Nat
  name : Collate.Key

def sortKey (pair : String × Json) : SortKey :=
  ⟨pair.2 matches .obj _, keyOrder.idxOf pair.1, Collate.key pair.1⟩

def SortKey.le (a b : SortKey) : Bool :=
  if a.object != b.object then !a.object
  else if a.rank != b.rank then a.rank < b.rank
  else Collate.le a.name b.name

def sortFields (fields : Json.Fields) : Json.Fields :=
  let decorated := fields.filterMap fun p => if p.1 == "__proto__" then none else some (sortKey p, p)
  (decorated.mergeSort fun a b => a.1.le b.1).map Prod.snd

def canonical : Json → Json
  | .arr items => .arr (items.map fun item => canonical item)
  | .obj fields => Json.object (sortFields (fields.map fun pair => (pair.1, canonical pair.2)))
  | other => other
termination_by value => sizeOf value
decreasing_by
  · decreasing_tactic
  · rename_i hp
    have h := List.sizeOf_lt_of_mem hp
    cases pair
    simp_all
    omega

def patched (s : State) : Bool := s.packages.fields.any (fun p => truthy (p.2.get "patched"))

def extended (s : State) : Bool :=
  s.extensions.isSome || s.npmExtension.isSome ||
    s.packages.fields.any (fun p => truthy (p.2.get "packageExtensionsApplied") ||
      truthy (p.2.get "npmExtensionApplied"))

/-- Integer lock versions are compared directly. Preserve decimal comparison
    for malformed, fractional version values read from an input file. -/
def below (version : Json) (threshold : Nat) : Bool :=
  let n := numericVersion version
  if n.exponent == 0 then decide (n.mantissa < Int.ofNat threshold)
  else decide (n < (threshold : Decimal))

def needsUpgrade (s : State) : Bool :=
  !s.options.hidden && below s.version 4 && (patched s || extended s)

def outputVersion (s : State) : Json :=
  if s.options.hidden then .num 3 else if needsUpgrade s then .num 4 else s.version

def project (data version : Json) (hidden : Bool) : Json :=
  let out := data.set "lockfileVersion" version
  if hidden then
    (out.set "packages" ((data.get "packages").erase "")).erase "dependencies"
  else if !below version 3 then out.erase "dependencies"
  else if below version 2 then out.erase "packages"
  else out

def commit (s : State) : Json :=
  project s.data (outputVersion s) s.options.hidden

def upgradeMessage (hasPatch : Bool) (current : String) : String :=
  let why := if hasPatch then "patchedDependencies requires" else "manifest extensions require"
  s!"{why} lockfileVersion 4; upgrading the lockfile from version {current}."

def conversionMessage (relative previous next : String) :=
  s!"Converting lock file ({relative}) from v{previous} -> v{next}"

def warnings (s : State) (relative : String) : List String := Id.run do
  let mut out := []
  if needsUpgrade s then
    out := [upgradeMessage (patched s) (Inspect.asString s.version)]
  if !s.options.hidden then
    if let some original := s.originalVersion then
      if original != outputVersion s then
        out := out ++ [conversionMessage relative (Inspect.asString original) (Inspect.asString (outputVersion s))]
  return out

inductive Format where
  | inferLayout
  | compact
  | indent (spaces : String)
  deriving Repr, BEq, Inhabited

def stringify (s : State) (format := Format.inferLayout) : String :=
  let layout := s.layout.getD {}
  let indent := match format with
    | .inferLayout => if layout.indent.isEmpty then "  " else layout.indent
    | .compact => ""
    | .indent value => (value.take 10).toString
  let text := (canonical (commit s)).render indent
  if indent.isEmpty then text else
    let newline := if layout.newline.isEmpty then "\n" else layout.newline
    (text ++ "\n").replace "\n" newline

end Vnpm.Lockfile
