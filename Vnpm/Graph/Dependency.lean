import Vnpm.Data.Nfkd
import Std.Data.HashSet
import Vnpm.Package.Normalize
import Vnpm.Package.Spec

namespace Vnpm.Graph

inductive Kind where
  | prod | dev | optional | peer | peerOptional | workspace
  deriving DecidableEq, Repr, Inhabited

def Kind.label : Kind → String
  | .prod => "prod"
  | .dev => "dev"
  | .optional => "optional"
  | .peer => "peer"
  | .peerOptional => "peerOptional"
  | .workspace => "workspace"

def Kind.isPeer (k : Kind) := k == .peer || k == .peerOptional
def Kind.isOptional (k : Kind) := k == .optional || k == .peerOptional

/-- CaseInsensitiveMap on string keys uses compatibility decomposition
    before default (locale-independent) lowercase conversion. -/
def slotKey (name : String) := JS.Nfkd.mapKey name

theorem slotKey_ascii (name : String) (ascii : name.utf8ByteSize = name.length) :
    slotKey name = name.toLower := by
  simp [slotKey, JS.Nfkd.mapKey, JS.Nfkd.normalize, JS.lower, ascii]

structure Dependency where
  name : String
  spec : String
  kind : Kind := .prod
  accept : Option String := none
  original : Option String := none
  /-- Cache the graph slot key once per declaration. Changing the name
      requires a new witness, including on inherited Edge records. -/
  slotName : { value : String // value = name.toLower } := ⟨_, rfl⟩
  deriving DecidableEq, Repr, Inhabited

/-- Internal workspace candidates are listed in priority order. Entries
    from a JS Map are assignments in insertion order to edgesOut. -/
inductive WorkspaceOrder where
  | priority | insertion
  deriving DecidableEq, Repr, Inhabited

structure Scope where
  top : Bool := true
  globalTop : Bool := false
  inStore : Bool := false
  legacyPeerDeps : Bool := false
  workspaces : List (String × String) := []
  workspaceOrder : WorkspaceOrder := .priority
  deriving DecidableEq, Repr

namespace Dependency

open Package.Update

def key (d : Dependency) := d.slotName.val

theorem key_eq (d : Dependency) : d.key = d.name.toLower := d.slotName.property

/-- Reuse the declared lowercase key for ASCII names. Non-ASCII names
    require decomposition of the original spelling before lowercasing. -/
def indexKey (d : Dependency) :=
  if d.name.utf8ByteSize == d.name.length then d.key else slotKey d.name

theorem indexKey_eq (d : Dependency) : d.indexKey = slotKey d.name := by
  unfold indexKey
  split
  · rename_i ascii
    rw [key_eq, slotKey_ascii d.name (beq_iff_eq.mp ascii)]
  · rfl

def rawSpec (d : Dependency) := d.original.getD d.spec

def group (pkg : Json) (kind : Kind) (entries : Json.Fields) :
    Except String (List Dependency) :=
  entries.mapM fun (name, raw) => do
    let .str spec := raw | throw "must provide string spec"
    let accept ← match (pkg.get "acceptDependencies").get? name with
      | none => pure none
      | some (.str s) => pure (some (if s.isEmpty then "*" else s))
      | _ => throw "accept field must be a string if provided"
    return { name, spec, kind, accept }

/-- Ordinary edges use insertion order. Replacing a name moves it to the end.
    Once a workspace owns the name, later manifest entries cannot displace it. -/
def attach (deps : List Dependency) (dep : Dependency) : List Dependency :=
  if deps.any (fun d => d.indexKey == dep.indexKey && d.kind == .workspace) then deps
  else deps.filter (·.indexKey != dep.indexKey) ++ [dep]

/-- Preserve the first workspace for each case-insensitive name. Later
    declarations of the same name have no effect. Accumulate in reverse
    order so the second pass sees the most recent eligible entry first. -/
def eligibleRev : List Dependency → Std.HashSet String → List Dependency → List Dependency
  | [], _, acc => acc
  | d :: ds, fixed, acc =>
    if d.indexKey ∈ fixed then eligibleRev ds fixed acc
    else eligibleRev ds (if d.kind = .workspace then fixed.insert d.indexKey else fixed) (d :: acc)

/-- Walk eligible declarations backwards, keeping the last occurrence
    and restoring the order of the surviving declarations. -/
def latest : List Dependency → Std.HashSet String → List Dependency → List Dependency
  | [], _, acc => acc
  | d :: ds, seen, acc =>
    if d.indexKey ∈ seen then latest ds seen acc
    else latest ds (seen.insert d.indexKey) (d :: acc)

def assemble (declared : List Dependency) := latest (eligibleRev declared {} []) {} []

/-- A later assignment removes any previous spelling of the same key
    and moves the replacement to the end. All paths have been checked
    before this step, including paths of displaced declarations. -/
def registerWorkspaces (order : WorkspaceOrder) (deps : List Dependency) :=
  match order with
  | .priority => deps
  | .insertion => latest deps.reverse {} []

/-- The caller supplies the normalized package of the node. Validate the manifest
    before registering workspaces, as the Node constructor precedes the setter. -/
def collect (pkg : Json) (scope : Scope := {}) : Except String (List Dependency) := do
  let peer := pkg.get "peerDependencies"
  let peerFields := match peer with
    | .obj _ | .arr _ => if scope.legacyPeerDeps then [] else entries peer
    | _ => []
  let (optional, required) := peerFields.partition fun (name, _) =>
    truthy (((pkg.get "peerDependenciesMeta").get name).get "optional")
  let peers ← group pkg .peer required
  let others ← group pkg .peerOptional optional
  let prod ← group pkg .prod (entries (pkg.get "dependencies"))
  let opt ← group pkg .optional (entries (pkg.get "optionalDependencies"))
  let dev ← if scope.top && !scope.globalTop && !scope.inStore then
    group pkg .dev (entries (pkg.get "devDependencies"))
    else pure []
  let workspaces ← scope.workspaces.mapM fun (name, path) => do
    let spec := "file:" ++ path
    if Package.Spec.tarball spec then throw "workspace edges must be a symlink"
    pure ({name, spec, kind := .workspace} : Dependency)
  return assemble (registerWorkspaces scope.workspaceOrder workspaces ++ peers ++ others ++ prod ++ opt ++ dev)

end Dependency

end Vnpm.Graph
