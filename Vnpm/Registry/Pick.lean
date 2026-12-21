import Vnpm.Data.Object
import Vnpm.Data.RunSort
import Vnpm.Package.Platform
import Vnpm.Package.Fix
import Vnpm.Package.Spec
import Vnpm.Registry.ReleaseTime

namespace Vnpm.Registry.Pick

open Package Update

structure Options where
  defaultTag : String := "latest"
  node : String := ""
  npm : String := ""
  before : Option Int := none
  includeStaged : Bool := false
  avoid : String := ""
  avoidStrict : Bool := false
  beforeDisplay : Option String := none
  deriving Repr

structure Error where
  code : String
  message : String
  kind : Option String := none
  wanted : Option String := none
  deriving Repr, BEq

structure Catalog where
  identity : Option String
  versions : Json
  staged : Json
  restricted : Json
  restrictionMessage : String
  tags : Json
  times : Json
  options : Options
  avoid : Option SemVer.Range

def catalog (doc : Json) (o : Options) : Catalog :=
  let policy := doc.get "policyRestrictions"
  { identity := (doc.get "name").string?, versions := doc.get "versions"
    staged := if o.includeStaged then (doc.get "stagedVersions").get "versions" else .null
    restricted := policy.get "versions", restrictionMessage := policy.text "message"
    tags := doc.get "dist-tags", times := doc.get "time", options := o
    avoid := if o.avoid.isEmpty then none else SemVer.Range.parse o.avoid true true }

/-- Missing names appear as "undefined" in diagnostics but npm-package-arg
    receives the absence itself when it forms the original request. -/
def Catalog.name (c : Catalog) := c.identity.getD "undefined"

def Catalog.eligible (c : Catalog) (v : String) : Bool :=
  let time := c.times.get v
  if !truthy time then true
  else (ReleaseTime.millis (time.string?.getD "")).any fun ms => c.options.before.all (ms ≤ ·)

def Catalog.avoided (c : Catalog) (v : String) := c.avoid.any (·.satisfies v)
def Catalog.forbidden (c : Catalog) (v : String) := truthy (c.restricted.get v)
def Catalog.unpublished (c : Catalog) (v : String) := truthy (c.staged.get v)
def Catalog.compatible (c : Catalog) (m : Json) := Platform.engineOk m c.options.npm c.options.node

def Catalog.exact (c : Catalog) (v : String) : Option Json :=
  (c.versions.get? v).filter truthy <|> (c.staged.get? v).filter truthy <|> c.restricted.get? v

def Catalog.decorate (c : Catalog) (m : Json) : Json :=
  if c.avoided (m.text "version") then m.set "_shouldAvoid" (.bool true) else m

structure Candidate where
  key : String
  version : SemVer.Version
  manifest : Json
  score : Nat
  deriving Repr

/-- Most significant criterion first. The final three bits distinguish
    supported, deprecated and incompatible engines before comparing versions. -/
def score (avoid forbidden staged deprecated engine : Bool) : Nat :=
  [!avoid, !forbidden, !staged, !deprecated && engine, engine, !deprecated].foldl
    (fun acc flag => 2 * acc + if flag then 1 else 0) 0

def Catalog.candidate (c : Catalog) (r : SemVer.Range) (entry : String × Json) : Option Candidate := do
  let (key, m) := entry
  let v ← SemVer.parse key true
  guard (r.test v)
  let rank := score (c.avoided key) (c.forbidden key) (c.unpublished key)
    (truthy (m.get "deprecated")) (c.compatible m)
  return ⟨key, v, m, rank⟩

def ahead (b a : Candidate) :=
  a.score < b.score || (a.score == b.score && SemVer.cmp a.version b.version == .lt)

def better (a b : Candidate) : Candidate := if ahead b a then b else a

def best : List Candidate → Option Candidate
  | [] => none
  | first :: rest =>
    let lead := rest.foldl better first
    if (first :: rest).all (·.version.regular) then some lead
    else
      -- Distinct prerelease spellings may round to the same JS Number.
      -- In this case comparison ties need not be transitive.
      (RunSort.order ahead (first :: rest)).find? (·.score == lead.score)

def Catalog.preferred (c : Catalog) (text : String) (r : SemVer.Range) : Option Json := do
  let v := c.tags.text c.options.defaultTag
  guard (!v.isEmpty && (text == "*" || r.satisfies v))
  guard (!c.forbidden v && !c.avoided v && c.eligible v && !c.unpublished v)
  let m ← c.versions.get? v
  guard (truthy m && c.compatible m && !truthy (m.get "deprecated"))
  return m

def Catalog.available (c : Catalog) : Json.Fields :=
  (c.versions.fields ++ c.staged.fields ++ c.restricted.fields).filter (fun (key, _) => c.eligible key)

def Catalog.inRange (c : Catalog) (text kind : String) (requested := text) : Except Error (Option Json) := do
  let some r := SemVer.Range.parse text true | return none
  if let some chosen := c.preferred text r then return some chosen
  let entries := c.available
  if entries.isEmpty then
    throw ⟨"ENOVERSIONS", "No versions available for " ++ c.name, some kind, some requested⟩
  let winner := best (entries.filterMap (c.candidate r))
  return winner.map (fun picked => c.decorate picked.manifest)

def Catalog.spec (c : Catalog) (wanted : String) : Except Error Spec.Result :=
  (Spec.resolve ⟨"/", "/"⟩ (c.identity.getD "") wanted).mapError (fun e => ⟨e.code, e.message, none, none⟩)

def Catalog.select (c : Catalog) (wanted : String) : Except Error (Option Json) := do
  let spec ← c.spec (if wanted.isEmpty then c.options.defaultTag else wanted)
  match spec.source with
  | .registry (.tag _) =>
    if wanted.isEmpty then return ← c.inRange "*" "tag" wanted
    let v := c.tags.text wanted
    if c.eligible v then return (c.exact v).map c.decorate
    c.inRange ("<=" ++ v) "range"
  | .registry (.version _) =>
    if wanted.isEmpty then return ← c.inRange "*" "version" wanted
    let some v := SemVer.clean wanted true | return none
    if c.eligible v then return (c.exact v).map c.decorate
    return none
  | .registry (.range _) => c.inRange wanted "range"
  | _ => throw ⟨"", "Only tag, version, and range are supported", none, none⟩

def marked (m : Option Json) := m.any (fun pkg => truthy (pkg.get "_shouldAvoid"))

def outside (m : Option Json) (major : Bool) :=
  ((m.getD (.obj [])).set "_outsideDependencyRange" (.bool true)).set "_isSemVerMajor" (.bool major)

def Catalog.choose (c : Catalog) (wanted : String) : Except Error (Option Json) := do
  let result ← c.select wanted
  if !c.options.avoidStrict || !marked result then return result
  let caret ← c.select ("^" ++ (result.getD .null).text "version")
  if !marked caret then return some (outside caret false)
  let any ← c.select "*"
  if !marked any then return some (outside any true)
  throw ⟨"ETARGET", "No avoidable versions for " ++ c.name, none, none⟩

def Catalog.finish (c : Catalog) (wanted : String) (result : Option Json) : Except Error Json := do
  let picked := result.map Fix.fixBin
  let denied := picked.any fun m => c.forbidden (m.text "version")
  if let some pkg := picked then
    if !denied then return pkg
  let suffix := (c.options.before.map fun ms =>
    " with a date before " ++ c.options.beforeDisplay.getD (ReleaseTime.display ms)).getD ""
  let name := c.name ++ "@" ++ wanted ++ suffix
  let kind := some (← c.spec wanted).type
  if denied then
    throw ⟨"E403", "Could not download " ++ name ++ " due to policy violations:\n" ++ c.restrictionMessage, kind, some wanted⟩
  throw ⟨"ETARGET", "No matching version found for " ++ name ++ ".", kind, some wanted⟩

def pick (doc : Json) (wanted : String) (options : Options := {}) : Except Error Json := do
  let c := catalog doc options
  c.finish wanted (← c.choose wanted)

end Vnpm.Registry.Pick
