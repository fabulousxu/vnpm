import Vnpm.Graph.Virtual

namespace Vnpm.Graph

def Options.gitAddress (opts : Options) (raw : String) : Bool :=
  !raw.isEmpty && (Package.Spec.parse ⟨opts.root, opts.home⟩ raw).toOption.any (·.type == "git")

end Vnpm.Graph

namespace Vnpm.Graph.Actual

open Config Package

def consistent (installed locked : String) : Bool :=
  installed.isEmpty || locked.isEmpty || installed == locked

def fixed (root resolved : String) : String :=
  if resolved.startsWith "file:" then "file:" ++ Path.absolute root (resolved.drop 5).toString
  else resolved

/-- A matching lock may supply missing metadata. Never replace a known digest
    or copy resolution data across incompatible versions. -/
def decorate (root : String) (info : Json) (n : Node) : Node :=
  let version := info.text "version"
  let integrity := info.text "integrity"
  let resolved := fixed root (info.text "resolved")
  if consistent n.version version && consistent n.integrity integrity && consistent n.resolved resolved then
    { n with integrity := if n.integrity.isEmpty then integrity else n.integrity
             resolved := if n.resolved.isEmpty && !n.isLink then resolved else n.resolved }
  else n

def observed (opts : Options) (loc real : String) (pkg : Json) (error : Option Error := none) :
    Node :=
  let dest := if loc == real then none else some real
  let n := Node.create opts.root loc (Normalize.common pkg true) dest
  { n with error, inStore := !loc.isEmpty && n.realpath.contains "/node_modules/.store/" }

def globalPackage (nodes : List Node) : Json :=
  let deps := nodes.filterMap fun n => do
    guard (n.location == Location.dependency "" n.name)
    return (n.name, Json.str (if n.isLink then "file:" ++ n.realpath else "*"))
  .obj [("dependencies", Json.object deps)]

/-- A public lock describes a target, not an observed Git checkout.
    During a filesystem diff without a usable hidden lock, do not infer
    the installed commit from a requested one with the same version. -/
def diffRecords (opts : Options) (records : Json) : Json :=
  .obj (records.fields.filter fun (_, info) =>
    let raw := info.text "resolved"
    !(raw.contains '#' && opts.gitAddress raw))

/-- A package-lock-only update may record a new tarball in both locks
    without replacing the installed directory. A directory mtime alone
    cannot certify its name or version. -/
def checkArchive (info : Json) : Bool :=
  let url := info.text "resolved"
  !Update.truthy (info.get "link") && !(info.text "version").isEmpty &&
    (url.isEmpty || url.startsWith "https://" || url.startsWith "http://")

def matchesArchive (name : String) (info pkg : Json) : Bool :=
  !checkArchive info ||
    (pkg.text "name" == info.text "name" name && pkg.text "version" == info.text "version")

/-- After a cache miss, do not borrow a digest or URL from the public
    lock for a different package occupying the same slot. -/
def decorateObserved (root : String) (info : Json) (n : Node) (installing : Bool) : Node :=
  if installing && !matchesArchive n.name info n.pkg then n else decorate root info n

def records (opts : Options) (nodes : List Node) (packages : Json) (installing := false) : List Node :=
  if opts.global then
    let pkg := globalPackage nodes
    nodes.map fun n => if n.isRoot then { n with pkg } else n
  else
    let locked := Std.HashMap.ofList packages.fields
    nodes.map fun n => decorateObserved opts.root (locked[n.location]?.getD .null) n installing

/-- The isolated layout keeps an undeclared workspace off disk at the
    project root. Only a direct filesystem child can back this virtual
    slot. A missing declared dependency must remain visibly missing. -/
def workspaceLink (opts : Options) (known : Map Node) (pkg : Json)
    (name path : String) : Option Node := do
  guard (opts.linked && !opts.global)
  let loc := Location.dependency "" name
  guard (!known.contains loc)
  guard (["dependencies","devDependencies","optionalDependencies","peerDependencies"].all
    (fun field => ((pkg.get field).get? name).isNone))
  let target ← known[Path.relative opts.root path]?
  guard ((target.place opts known).fsParent == some "")
  return {Node.create opts.root loc target.pkg (some target.target) with name,synthesized := true}

/-- The root's children use normalized names, unlike the exact keys of
    manifest declarations. A nested package cannot occupy a root slot. -/
def occupied (nodes : List Node) : Std.HashSet String :=
  Std.HashSet.ofList (nodes.filterMap fun n =>
    if n.location == Location.dependency "" n.name then some (slotKey n.name) else none)

/-- The first synthesized link also occupies a slot for all later entries
    in the workspace map. Missing targets never reserve a slot. -/
def fillSlots (used : Std.HashSet String) : List Node → List Node
  | [] => []
  | n :: ns =>
    let key := slotKey n.name
    if used.contains key then fillSlots used ns
    else n :: fillSlots (used.insert key) ns

def workspaces (opts : Options) (nodes : List Node) : List Node := Id.run do
  if !opts.linked || opts.global || opts.workspaces.isEmpty then return nodes
  let known := Std.HashMap.ofList (nodes.map fun n => (n.location,n))
  let some root := known[""]? | return nodes
  let candidates := opts.workspaces.filterMap fun (name,path) => workspaceLink opts known root.pkg name path
  return nodes ++ fillSlots (occupied nodes) candidates

def build (opts : Options) (nodes : List Node) (packages : Json) (installing := false) : Except Error Tree := do
  let tree ← Tree.build opts (workspaces opts (records opts nodes packages installing)) packages
  Flags.calculate (← Overrides.applyRoot tree)

end Vnpm.Graph.Actual
