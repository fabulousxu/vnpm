import Vnpm.Data.Json
import Vnpm.SemVer.RangeParse

namespace Vnpm.Package.DevEngines

def engines := ["packageManager","runtime","cpu","libc","os"]
def properties := ["name","version","onFail"]
def policies := ["ignore","warn","error","download"]

/-- A malformed dependency aborts validation. A well-formed mismatch
    contributes a diagnostic only if none of its alternatives match. -/
def dependency (engine : String) (current required : Json) : Except String (Option String) := do
  let .obj fields := required | throw s!"Invalid non-object value for \"{engine}\""
  for (prop, _) in fields do
    if !properties.contains prop then throw s!"Invalid property \"{prop}\" for \"{engine}\""
  let some name := required.get? "name" | throw s!"Missing \"name\" property for \"{engine}\""
  let invalid := fun key => s!"Invalid non-string value for \"{key}\" within \"{engine}\""
  let .str name := name | throw (invalid "name")
  let actual := current.text "name"
  if actual.isEmpty then throw s!"Unable to determine \"name\" for \"{engine}\""
  if let some action := required.get? "onFail" then
    let .str policy := action | throw (invalid "onFail")
    if !policies.contains policy then throw s!"Invalid onFail value \"{policy}\" for \"{engine}\""
  if name != actual then
    return some s!"Invalid name \"{name}\" does not match \"{actual}\" for \"{engine}\""
  if let some value := required.get? "version" then
    let .str version := value | throw (invalid "version")
    let host := current.text "version"
    if host.isEmpty then throw s!"Unable to determine \"version\" for \"{engine}\" \"{name}\""
    let message := s!"version \"{version}\" does not match \"{host}\" for \"{engine}\""
    if let some range := SemVer.Range.parse version then
      if !range.satisfies host then return some ("Invalid semver " ++ message)
    else if version != host then return some ("Invalid " ++ message)
  return none

inductive Severity where
  | ignore | warn | error
  deriving Repr, DecidableEq

def severity (item : Json) : Severity :=
  match item.text "onFail" with
  | "ignore" => .ignore
  | "warn" => .warn
  | _ => .error

structure Finding where
  engine : String
  current : Json
  required : Json
  messages : List String
  level : Severity
  deriving Repr, BEq

def alternatives (required : Json) : List Json :=
  match required with
  | .arr xs => xs
  | _ => [required]

def finding (engine : String) (actual required : Json) (results : List (Option String)) : Option Finding :=
  if results.isEmpty || results.contains none then none
  else some ⟨engine,actual,required,results.filterMap id,
    severity ((alternatives required).getLast?.getD .null)⟩

def check (wanted current : Json) : Except String (List Finding) := do
  let .obj fields := wanted | throw "Invalid non-object value for \"devEngines\""
  let mut failures := []
  for (engine, required) in fields do
    if !engines.contains engine then throw s!"Invalid property \"devEngines.{engine}\""
    let actual := current.get engine
    let results ← (alternatives required).mapM (dependency engine actual)
    if let some f := finding engine actual required results then failures := f :: failures
  return failures.reverse

structure Review where
  warnings : List Finding
  blocked : Option Finding
  deriving Repr, BEq

/-- Warn entries precede any errors downgraded by --force. -/
def review (failures : List Finding) (force : Bool) : Review :=
  let warnings := failures.filter (·.level == .warn)
  let errors := failures.filter (·.level == .error)
  if force then ⟨warnings ++ errors,none⟩ else ⟨warnings,errors.head?⟩

def summary (f : Finding) (first := true) : String :=
  let intro := if first then ["The developer of this package has specified the following through devEngines"] else []
  String.intercalate "\n" (intro ++ ["Invalid devEngines." ++ f.engine] ++ f.messages)

end Vnpm.Package.DevEngines
