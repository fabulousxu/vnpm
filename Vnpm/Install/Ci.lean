import Vnpm.Resolver.Patches
import Vnpm.Graph.Actual
import Vnpm.Graph.RegistryAlias

namespace Vnpm.Install.Ci

open Graph Resolver Package

structure Item where
  location : String
  name : String
  version : String
  patched : Option Json := none
  deriving Repr

def Item.label (n : Item) := n.name ++ "@" ++ n.version

def Item.patchKey (n : Item) :=
  let field := fun k => (n.patched.bind (·.get? k)).filter Update.truthy
  (field "integrity", field "path")

def issue (old : Option Item) (entry : Item) : List String := Id.run do
  let some lock := old | return [s!"Missing: {entry.label} from lock file"]
  let version := if lock.version == entry.version then []
    else [s!"Invalid: lock file's {lock.label} does not satisfy {entry.label}"]
  if lock.patchKey == entry.patchKey then return version
  let msg := match lock.patched, entry.patched with
    | none, some _ =>
      s!"Invalid: package.json declares a patch for {entry.label} that the lock file does not record " ++
        "(it may have been skipped with --ignore-patch-failures). " ++
        "Fix the patch and reinstall, or remove its patchedDependencies entry"
    | some _, none => s!"Invalid: lock file records a patch for {lock.label} that package.json no longer declares"
    | _, _ => s!"Invalid: patch for {entry.label} does not match the patch recorded in the lock file"
  return version ++ [msg]

def inventory (locked : Graph.Map Item) (ideal : List Item) :=
  ideal.flatMap fun n => issue locked[n.location]? n

def ofTree (t : Tree) (patch : String → Option Json) : List Item :=
  t.all.map fun n => ⟨n.location, n.name, n.version, patch n.location⟩

def compareTrees (t ideal : Tree) (p : Patches.Plan) :=
  let old := ofTree t (fun loc => (t.lock[loc]?.bind (·.get? "patched")).filter Update.truthy)
  let desired := ofTree ideal fun loc => p.byLocation[loc]?.map (·.json)
  inventory (Std.HashMap.ofList (old.map fun n => (n.location, n))) desired

/-- An unchanged version need not identify the same Git tree. Different
    versions and absent records already have inventory diagnostics. -/
def gitIssues (locked : Tree) (n : Node) : List String :=
  match locked.node? n.location with
  | none => []
  | some old =>
    if old.version == n.version && old.resolved != n.resolved &&
        (locked.opts.gitAddress old.resolved || locked.opts.gitAddress n.resolved) then
      [s!"Invalid: Git source for {n.name}@{n.version} does not match the lock file"]
    else []

def provenance (rules : Extensions.Table) (n : Node) : List String := Id.run do
  if n.isRoot || n.workspace then return []
  let name := if n.packageName.isEmpty then n.name else n.packageName
  let conflicts := match rules.select name n.version with
    | .error e => ["Invalid: " ++ e.message]
    | .ok _ => []
  let some applied := n.extensionApplied | return conflicts
  let key := applied.text "selector" "undefined"
  if rules.rules.any (·.key == key) && rules.wouldMatch name n.version then return conflicts
  return conflicts ++ [s!"Invalid: stale packageExtensions provenance for {n.name}@{n.version} (selector \"{key}\")"]

def packageExtensions (locked : Option Json) (ideal : Option String) (raw : Option Json)
    (nodes : List Node) : List String := Id.run do
  if !ExtensionRules.sameHash locked ideal then
    if locked.isNone then return ["Missing: packageExtensions state from lock file"]
    if ideal.isNone then return ["Invalid: lock file records packageExtensions state but package.json has none"]
    return ["Invalid: packageExtensions in package.json do not match the lock file"]
  match Extensions.compile raw with
  | .error e => return ["Invalid: " ++ e.message]
  | .ok rules => return nodes.flatMap (provenance rules)

def npmExtension (locked : Option Json) (observed : Option String) (applied : Bool) : List String :=
  match observed with
  | some hash =>
    if locked.isNone then ["Missing: .npm-extension state from lock file"]
    else if locked != some (.str hash) then ["Invalid: .npm-extension file does not match the lock file"]
    else []
  | none =>
    if locked.isSome || applied then
      ["Invalid: lock file records .npm-extension state but no .npm-extension file is present"]
    else []

def validate (state : Lockfile.State) (t ideal : Tree) (p : Patches.Plan)
    (hash : Option String) (file : Except Graph.Error (Option String)) : List String :=
  let applied := t.all.any fun n => t.lock[n.location]?.any (fun doc => Update.truthy (doc.get "npmExtensionApplied"))
  let (readErrors, observed) := match file with
    | .ok val => ([], val)
    | .error e => (["Invalid: " ++ e.message], none)
  let raw := (ideal.node? "").bind (·.pkg.get? "packageExtensions")
  compareTrees t ideal p ++ ideal.all.flatMap (gitIssues t) ++
    (RegistryAlias.conflicts t).map RegistryAlias.Conflict.message ++
    packageExtensions state.extensions hash raw t.all ++
    readErrors ++ npmExtension state.npmExtension observed applied

def unsynced (errors : List String) :=
  "`npm ci` can only install packages when your package.json and package-lock.json are in sync. " ++
    "Please update your lock file with `npm install` before continuing.\n\n" ++ String.intercalate "\n" errors

def missing := "The `npm ci` command can only install with an existing\n" ++
  "package-lock.json with lockfileVersion >= 1. Run an install with npm@5\n" ++
  "or later to generate a package-lock.json file, then try again."

/-- A successful ci plan specifies only the cleanup roots. The executor
    cannot obtain one from failed validation. Dry runs have no roots. -/
def cleanup (errors : List String) (dry : Bool) (paths : List String) : Except String (List String) :=
  if !errors.isEmpty then .error (unsynced errors)
  else .ok (if dry then [] else paths)

end Vnpm.Install.Ci
