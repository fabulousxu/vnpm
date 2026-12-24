import Vnpm.Data.NameOrder
import Vnpm.Lockfile.Load
import Vnpm.Config.Paths

namespace Vnpm.Lockfile

open Package.Update

def keyOrder := ["name", "version", "lockfileVersion", "resolved", "integrity", "requires",
  "packages", "dependencies"]

/-- Sort leaf values and arrays ahead of records, then by the position
    in shrinkwrap's preferred-key list. Other keys share the last slot. -/
def priority (p : String × Json) : Nat :=
  (if p.2 matches .obj _ then keyOrder.length + 1 else 0) + keyOrder.idxOf p.1

def visibleFields (fields : Json.Fields) := fields.filter (·.1 != "__proto__")

def prioritize (fields : Json.Fields) : Json.Fields :=
  fields.mergeSort fun a b => priority a <= priority b

def sortFields (fields : Json.Fields) : Json.Fields :=
  prioritize (Collate.sortBy (visibleFields fields) Prod.fst)

/-- Only mixed or non-ASCII objects need external weights. Include all
    their sibling names so a mixed pair can be compared. -/
def localNames (fields : Json.Fields) : List String :=
  let names := fields.map Prod.fst
  if NameOrder.printable names then [] else names

def orderNames : Json → List String
  | .arr items => items.flatMap fun item => orderNames item
  | .obj fields => localNames fields ++ fields.flatMap fun pair => orderNames pair.2
  | _ => []
termination_by value => sizeOf value
decreasing_by
  · decreasing_tactic
  · rename_i hp
    have h := List.sizeOf_lt_of_mem hp
    cases pair
    simp_all
    omega

def sortChecked (table : Option NameOrder.Table) (fields : Json.Fields) : Option Json.Fields :=
  if NameOrder.printable (fields.map Prod.fst) then some (sortFields fields)
  else (NameOrder.sortBy? table fields Prod.fst).map fun xs => prioritize (visibleFields xs)

/-- Children are processed before a parent is enumerated. A missing
    rank anywhere cancels the entire result. -/
def canonicalM {m : Type → Type} [Monad m] (sort : Json.Fields → m Json.Fields) :
    Json → m Json
  | .arr items => do
    return .arr (← items.attach.mapM fun item => canonicalM sort item.val)
  | .obj fields => do
    let entries ← fields.attach.mapM fun pair => do
      return (pair.val.1, ← canonicalM sort pair.val.2)
    return Json.object (← sort entries)
  | other => pure other
termination_by value => sizeOf value
decreasing_by
  · have h := List.sizeOf_lt_of_mem item.property
    simp_all
    omega
  · have h := List.sizeOf_lt_of_mem pair.property
    rcases pair with ⟨⟨k,v⟩,p⟩
    simp_all
    omega

def canonical (data : Json) : Json := Id.run (canonicalM (m := Id) sortFields data)

def checkedCanonical (table : Option NameOrder.Table) (data : Json) : Option Json :=
  canonicalM (m := Option) (sortChecked table) data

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

def renderCanonical (s : State) (format : Format) (data : Json) : String :=
  let layout := s.layout.getD {}
  let indent := match format with
    | .inferLayout => if layout.indent.isEmpty then "  " else layout.indent
    | .compact => ""
    | .indent value => (value.take 10).toString
  let text := data.render indent
  if indent.isEmpty then text else
    let newline := if layout.newline.isEmpty then "\n" else layout.newline
    (text ++ "\n").replace "\n" newline

def stringify (s : State) (format := Format.inferLayout) : String :=
  renderCanonical s format (canonical (commit s))

end Vnpm.Lockfile
