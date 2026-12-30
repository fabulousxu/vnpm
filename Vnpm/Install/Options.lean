import Vnpm.Resolver.Requests
import Vnpm.Runtime.IdealInput
import Vnpm.Runtime.Trees
import Vnpm.Lifecycle.Environment

namespace Vnpm.Install

open Config Resolver

/-- config.flat is read before BaseCommand validates files and the
    environment. Arborist sees the cached values even when config.get has
    since converted a numeric string to false. Update reads save directly. -/
def cachedSwitch (cmd key : String) : Bool :=
  (key == "save" && cmd != "update") ||
  (key == "dry-run" && cmd != "ci" && cmd != "dedupe") ||
  ["package-lock", "package-lock-only", "format-package-lock", "bin-links", "install-links",
   "save-bundle", "save-dev", "save-optional", "save-peer", "save-prod",
   "save-exact", "omit-lockfile-registry-resolved", "legacy-peer-deps", "strict-peer-deps",
   "prefer-dedupe", "engine-strict"].contains key

def cachedValue (cmd key : String) (raw : Option Value) (checked : Value) : Value :=
  if cachedSwitch cmd key then
    match raw with
    | some v => .flag (if key == "save" then v != .flag false else v.truthy)
    | none => checked
  else checked

def forSource (cmd : String) (snapshot checked : Layers) (src : Source) : Layer :=
  let layer := checked.atSource src
  {layer with bindings := layer.bindings.map fun (k,v) =>
    (k, cachedValue cmd k (snapshot.read src k) v)}

/-- Reuse only the source's own binding. CLI has already been checked
    before flattening. Materialize each layer once for the whole install. -/
def libraryOptions (cmd : String) (snapshot checked : Layers) : Layers :=
  let update := forSource cmd snapshot checked
  (((checked.set .global (update .global)).set .user (update .user)).set .project
    (update .project)).set .env (update .env)

/-- find-dupes writes dry-run with Config.set and invalidates flatOptions.
    ci instead reads dry-run directly for cleanup and keeps the independent
    Arborist decision for materialization. -/
def invocation (cmd : String) (snapshot : Layers) (loaded : Runtime.Loaded) : Runtime.Loaded :=
  {loaded with
    config := if cmd == "find-dupes" then loaded.config else libraryOptions cmd snapshot loaded.config
    ciPreview := cmd == "ci" && snapshot.enabled "dry-run"}

def strategy (cfg : Layers) : Place.Strategy :=
  if cfg.isGlobal then .shallow
  else match cfg.string "install-strategy" with
    | "shallow" => .shallow
    | "nested" => .nested
    | _ => .hoisted

def saveType (cfg : Layers) : Option Package.Dependencies.SaveType :=
  if cfg.flag "save-peer" then
    if cfg.flag "save-optional" then some .peerOptional else some .peer
  else if cfg.flag "save-dev" then some .dev
  else if cfg.flag "save-optional" then some .optional
  else if cfg.flag "save-prod" then some .prod
  else none

def save (cfg : Layers) (cmd : String) : Bool :=
  cmd != "ci" && (cmd != "update" || (cfg.find "save").any (·.1 != .defaults)) && cfg.flag "save"

def arguments (loaded : Runtime.Loaded) (cmd : String) (args : List String) (members : List String) :
    Requests.Change := Id.run do
  let cfg := loaded.config
  let common : Requests.Change := {
    saveType := saveType cfg, saveBundle := cfg.flag "save-bundle"
    workspaces := members, includeRoot := cfg.flag "include-workspace-root" }
  match cmd with
  | "install" =>
    let root := loaded.paths.base cfg.isGlobal
    let filtered := args.filter fun arg => Path.absolute loaded.ctx.cwd arg != root
    return {common with add := if filtered.isEmpty && cfg.isGlobal then ["."] else filtered}
  | "uninstall" => return {common with remove := args}
  | "update" => return {common with updateAll := args.isEmpty, update := args}
  | _ => return common

def input (loaded : Runtime.Loaded) (cmd : String) : Runtime.IdealInput.Options :=
  let cfg := loaded.config
  let graph := Runtime.graphOptions loaded
  { graph := if cmd == "ci" then {graph with extension.ignore := true} else graph
    useLock := cmd == "ci" || cfg.flag "package-lock" || cfg.flag "package-lock-only"
    lock.requested := (cfg.string "lockfile-version").toNat? }

def settings (cfg : Layers) (cmd : String) (platform : Lifecycle.Platform) (libc : String) : Settings :=
  let dedupe := cmd == "dedupe" || cmd == "find-dupes"
  let placement : Place.Options := {
    force := cfg.flag "force", strict := cfg.flag "strict-peer-deps"
    legacy := cfg.flag "legacy-peer-deps", strategy := strategy cfg }
  { placement, preferDedupe := dedupe || cfg.flag "prefer-dedupe", save := save cfg cmd
    pruneAll := cmd == "prune"
    workspacePaths := cmd != "prune" && !cfg.flag "package-lock-only" && !cfg.isGlobal
    omitted := (cfg.values "omit").map (·.render), engineStrict := cfg.flag "engine-strict"
    host := ⟨platform.os, platform.arch, libc⟩, node := "v" ++ platform.node, npm := cfg.toolVersion
    target := ⟨cfg.string "os" platform.os, cfg.string "cpu" platform.arch, cfg.string "libc" libc⟩ }

end Vnpm.Install
