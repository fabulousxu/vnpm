import Vnpm.Audit.Bulk

namespace Vnpm.Audit.Signatures

open Graph Package

structure Info where
  name : String
  version : String
  location : String
  registry : String
  kind : String
  deriving Repr, BEq

def Info.id (info : Info) := info.name ++ "@" ++ info.version

def Info.json (info : Info) := Json.obj [
  ("name",.str info.name),("version",.str info.version),("type",.str info.kind),
  ("location",.str info.location),("registry",.str info.registry)]

def dependencyType (kind : Kind) :=
  if kind.isOptional then "optionalDependencies"
  else if kind.isPeer then "peerDependencies"
  else if kind == .dev then "devDependencies"
  else "dependencies"

def specification (ctx : Spec.Context) (edge : Edge) : Option Spec.Result := do
  let name := match Spec.parse ctx edge.spec with
    | .ok ⟨_,.alias sub _⟩ => sub.name.getD edge.name
    | _ => edge.name
  (Spec.parse ctx (name ++ "@" ++ edge.spec)).toOption

def omitted (flags : Flags) (kinds : List String) :=
  (flags.dev && kinds.contains "dev") || (flags.optional && kinds.contains "optional") ||
    (flags.peer && kinds.contains "peer")

def valid (edge : Edge) (spec : Spec.Result) (n : Node) (flags : Flags) (kinds : List String) :=
  !(edge.problem == some .missing && dependencyType edge.kind != "dependencies") &&
    !n.workspace && !n.version.isEmpty && spec.registry && !omitted flags kinds

def candidate (edge : Edge) (spec : Spec.Result) (registry : String) (n : Node)
    (flags : Flags) (kinds : List String) : Option Info :=
  if valid edge spec n flags kinds then
    some ⟨spec.request.name.getD edge.name,n.version,n.location,registry,dependencyType edge.kind⟩
  else none

def edges (s : Bulk.Scope) :=
  (s.tree.all.filter fun n => s.allowed.isEmpty || s.allowed.contains n.target).flatMap fun n =>
    s.tree.edgesOut n.location

structure Source where
  registry : String
  package? : Option Info

def source (s : Bulk.Scope) (registry : Option String → String) (edge : Edge) : Option Source := do
  let spec ← specification ⟨s.tree.opts.root,s.tree.opts.home⟩ edge
  let base := registry spec.request.scope?
  let item := do
    let n ← s.tree.node? (← edge.dest)
    candidate edge spec base n (s.tree.flagsAt n.location) s.omitted
  return ⟨base,item⟩

/-- An installation may be reached by several different incoming edges.
    The first eligible edge determines its dependency type. -/
def unique (seen : Locations) : List Info → List Info
  | [] => []
  | x :: xs => if seen.contains x.location then unique seen xs
    else x :: unique (seen.insert x.location) xs

structure Inventory where
  registries : List String
  items : List Info

def empty := "found no installed dependencies to audit"
def unsupported := "found no dependencies to audit that were installed from a supported registry"

def inventory (s : Bulk.Scope) (registry : Option String → String) : Except String Inventory := do
  let links := edges s
  if links.isEmpty then throw empty
  let sources := links.filterMap (source s registry)
  return ⟨Bulk.distinct {} (sources.map Source.registry),unique {} (sources.filterMap Source.package?)⟩

inductive Problem where
  | signature
  | attestation
  deriving BEq, Repr

def Problem.code : Problem → String
  | .signature => "EINTEGRITYSIGNATURE"
  | .attestation => "EATTESTATIONVERIFY"

structure Failure where
  problem : Problem
  message : String
  keyId : Option String := none
  signature : Option String := none
  predicateType : Option String := none

structure Attestations where
  metadata : Json
  bundles : List Json

structure Verified where
  signed : Bool
  attestations : Option Attestations := none

/-- The verifier reports a successful *check* even when signatures were
    absent. Presence, verification failure and missing data are distinct. -/
structure Checked where
  info : Info
  supported : Bool
  integrity : Option String := none
  resolved : Option String := none
  verdict : Except Failure Verified

namespace Checked

def signed (r : Checked) := r.verdict.toOption.any (·.signed)
def attested (r : Checked) := r.verdict.toOption.any (·.attestations.isSome)
def missing (r : Checked) := r.supported && r.verdict.toOption.any (!·.signed)
def invalid (r : Checked) := r.verdict matches .error _

def details (r : Checked) : Option Json := do
  let a ← (← r.verdict.toOption).attestations
  return .obj [("name",.str r.info.name),("version",.str r.info.version),
    ("location",.str r.info.location),("registry",.str r.info.registry),
    ("attestations",a.metadata),("attestationBundles",.arr a.bundles)]

def issue (r : Checked) : Json := Id.run do
  let err := match r.verdict with | .error e => some e | .ok _ => none
  let fields : List (String × Option String) := [
    ("code",err.map (·.problem.code)),("message",err.map (·.message)),
    ("integrity",r.integrity),("keyid",err.bind (·.keyId)),
    ("location",some r.info.location),("name",some r.info.name),("registry",some r.info.registry),
    ("resolved",r.resolved),("signature",err.bind (·.signature)),
    ("predicateType",err.bind (·.predicateType)),("type",err.map fun _ => r.info.kind),
    ("version",some r.info.version)]
  return .obj (fields.filterMap fun (k,v) => v.map fun s => (k,.str s))

end Checked

structure Report where
  checked : List Checked

namespace Report

def audited (r : Report) := (r.checked.filter Checked.supported).length
def signed (r : Report) := (r.checked.filter Checked.signed).length
def attested (r : Report) := (r.checked.filter Checked.attested).length
def missing (r : Report) := Collate.sortBy (r.checked.filter Checked.missing) (·.info.name)
def invalid (r : Report) := Collate.sortBy (r.checked.filter Checked.invalid) (·.info.name)
def verified (r : Report) := r.checked.filterMap Checked.details

def supported (r : Report) := r.audited > 0 || r.attested > 0
def exitCode (r : Report) : UInt32 := if r.invalid.isEmpty && r.missing.isEmpty then 0 else 1

def json (r : Report) (details : Bool) :=
  let data := Json.obj [("invalid",.arr (r.invalid.map Checked.issue)),("missing",.arr (r.missing.map Checked.issue))]
  if details then data.set "verified" (.arr r.verified) else data

end Report

end Vnpm.Audit.Signatures
