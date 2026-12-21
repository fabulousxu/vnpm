import Vnpm.Arborist.Command
import Vnpm.Install.Options

namespace Vnpm.Arborist.Plan

open Config Resolver

def value (v : Json) : Value :=
  match v with
  | .bool b => .flag b
  | .str s => .text s
  | .num n => .number n
  | _ => .null

/-- Work from the Arborist options, without loading npmrc, npm_config_*
    layers, or any credentials from a project or user's npm installation. -/
def forwarded := [
  "before", "cache", "offline", "prefer-offline", "prefer-online", "registry",
  "fetch-retries", "fetch-retry-factor", "fetch-retry-mintimeout", "fetch-retry-maxtimeout",
  "fetch-timeout", "user-agent", "replace-registry-host", "omit-lockfile-registry-resolved",
  "include-staged", "global", "force", "package-lock", "package-lock-only", "save",
  "save-prefix", "dry-run", "bin-links", "install-links", "legacy-peer-deps", "strict-peer-deps",
  "prefer-dedupe", "install-strategy", "ignore-scripts", "foreground-scripts", "script-shell",
  "rebuild-bundle", "format-package-lock", "ignore-extension", "extension-file",
  "allow-unused-patches", "ignore-patch-failures", "dangerously-allow-all-scripts",
  "engine-strict", "os", "cpu", "libc", "audit", "audit-level", "include-workspace-root"]

def forwardedValues (o : Options) : Bindings :=
  forwarded.filterMap fun name => do
    let raw ← o.arb.get? (Options.camel name)
    return (name, value raw)

def defaultOn (o : Options) (name : String) :=
  (o.arb.get? name).map Package.Update.truthy |>.getD true

def grant : Json → Bool
  | .bool b => b
  | _ => false

/-- nopt records repeated switches as an array. Only repetitions of
    explicit true grants represent a single true switch. Keep the raw
    options for logging, including any duplicate or conflicting values. -/
def repeated (v : Json) : Bool :=
  match v with
  | .arr xs => !xs.isEmpty && xs.all grant
  | _ => false

/-- A default quick audit can be disabled explicitly. Unknown nopt
    switches repeat into arrays. An array must not revive a veto. -/
def audit : Option Json → Bool
  | some (.bool false) => false
  | some (.arr xs) => repeated (.arr xs)
  | _ => true

def fix (v : Json) := grant v || repeated v

def executionOptions (o : Options) : Options :=
  let key := "dangerouslyAllowAllScripts"
  if repeated (o.arb.get key) then {o with arb := o.arb.set key (.bool true)}
  else o

/-- Direct nopt leaves some opts untyped. Coerce the switches used by
    Arborist's constructor *before* a client or an installation is started.
    An arbitrary nonempty string cannot grant blanket script permission. -/
def switches (o : Options) : Bindings :=
  [("dry-run", .flag (o.flag "dryRun")),
   ("package-lock-only", .flag (o.flag "packageLockOnly")),
   ("ignore-scripts", .flag (o.flag "ignoreScripts")),
   ("offline", .flag (o.flag "offline")),
   ("audit", .flag (audit (o.arb.get? "audit"))),
   ("strict-allow-scripts", .flag (o.flag "strictAllowScripts")),
   ("dangerously-allow-all-scripts", .flag (grant (o.arb.get "dangerouslyAllowAllScripts"))),
   ("bin-links", .flag (defaultOn o "binLinks")),
   ("format-package-lock", .flag (defaultOn o "formatPackageLock")),
   ("rebuild-bundle", .flag (defaultOn o "rebuildBundle")),
   ("install-links", .flag (o.flag "installLinks")),
   ("prefer-offline", .flag (o.flag "preferOffline")),
   ("prefer-online", .flag (o.flag "preferOnline")),
   ("foreground-scripts", .flag (o.flag "foregroundScripts")),
   ("ignore-extension", .flag (o.flag "ignoreExtension"))]

def defaultTag (o : Options) :=
  let tag := o.arb.text "defaultTag"
  if tag.isEmpty then "latest" else tag

def layer (o : Options) : Layer :=
  let workspaces := if o.arb.get? "workspacesEnabled" == some (.bool false) then
      [("workspaces", Value.flag false)] else []
  let omission := (o.arb.get "omit").items.map fun raw => ("omit", value raw)
  let defaults : Bindings := [("tag", .text (defaultTag o)), ("user-agent", .null), ("loglevel", .text "error"),
    ("color", .flag false), ("progress", .flag false), ("fund", .flag false),
    ("omit", .emptyList), ("fetch-retries", .number 2)]
  {bindings := switches o ++ workspaces ++ omission.reverse ++ forwardedValues o ++ defaults}

def loaded (ctx : Config.Context) (o : Options) : Runtime.Loaded :=
  let cfg := (({} : Layers).set .defaults (defaults ctx)).set .cli (layer o)
  let root := o.arb.text "path"
  {ctx, config := cfg, paths := ⟨root, Path.parent root⟩, exportConfig := cfg}

def names (v : Json) (field : String) : Except Graph.Error (List String) :=
  v.items.mapM fun item =>
    match item with
    | .str name => pure name
    | _ => throw ⟨"EINVALIDARG", "Invalid package name in " ++ field⟩

def change (o : Options) : Except Graph.Error Requests.Change := do
  let update := o.arb.get "update"
  let saveType := Package.Dependencies.SaveType.parse? (o.arb.text "saveType")
  if o.flag "saveType" && saveType.isNone then
    throw ⟨"", "Invalid saveType " ++ Inspect.asString (o.arb.get "saveType")⟩
  return {
    add := ← names (o.arb.get "add") "add"
    remove := ← names (o.arb.get "rm") "rm"
    updateAll := Package.Update.truthy (update.get "all")
    update := ← names (update.get "names") "update"
    workspaces := ← names (o.arb.get "workspaces") "workspaces"
    includeRoot := o.flag "includeWorkspaceRoot"
    saveType, saveBundle := o.flag "saveBundle" }

/-- Only explicit false disables these two switches. Missing values keep
    the default, even though a missing --save does not ask bin/ideal to write. -/
def enabled : Json → Bool
  | .bool false => false
  | _ => true

def input (home : String) (o : Options) (lock : Lockfile.Options) : Runtime.IdealInput.Options :=
  let graph := o.graph home
  { graph := {graph with extension := ⟨o.flag "ignoreExtension", o.arb.text "extensionFile"⟩}
    lock, useLock := enabled (o.arb.get "packageLock") }

def save (o : Options) := enabled (o.arb.get "save")

def resolved (tree : Graph.Tree) (ns : Nat) :=
  "resolved " ++ toString tree.nodes.size ++ " deps in " ++ duration ns true

end Vnpm.Arborist.Plan
