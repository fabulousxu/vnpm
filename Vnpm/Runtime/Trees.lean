import Vnpm.Runtime.Actual
import Vnpm.Runtime.PackageFile

namespace Vnpm.Runtime

open Config CLI

def graphOptions (loaded : Loaded) : Graph.Options :=
  let cfg := loaded.config
  let root := Path.parent (loaded.paths.modules cfg.isGlobal)
  { root, home := loaded.ctx.home, installLinks := cfg.flag "install-links"
    global := cfg.isGlobal, legacyPeerDeps := cfg.flag "legacy-peer-deps"
    extensionHost := if cfg.isGlobal then none else some ⟨loaded.ctx.nodeExe,cfg.string "loglevel" == "silly"⟩
    extension := Graph.Extension.settings cfg, linked := cfg.string "install-strategy" == "linked" }

def graphError (cfg : Layers) (command root : String) (e : Graph.Error) : Result := Id.run do
  let code := e.code
  if code == "ENOLOCK" then
    let msg := "This command requires an existing lockfile."
    let detail := "Try creating one first with: npm i --package-lock-only\nOriginal error: " ++ e.message
    let key := paint (cfg.string "color" == "always") "94" "39" command
    let lines := (msg :: detail.splitOn "\n").map (key ++ " " ++ ·)
    let err := commandError cfg code (String.intercalate "\n" lines)
    return {err with stdout := if cfg.flag "json" then jsonError code msg detail else ""}
  if code == "ENOENT" then
    let detail := "This is related to npm not being able to find a file."
    let color := cfg.string "color" == "always"
    let key := paint color "94" "39"
    let lines := [key "syscall" ++ " lstat", key "path" ++ " " ++ root,
      key "errno" ++ " " ++ paint color "33" "39" "-2",
      key "enoent" ++ " " ++ e.message, key "enoent" ++ " " ++ detail, key "enoent"]
    let err := commandError cfg code (String.intercalate "\n" lines)
    return {err with exitCode := 254, stdout := if cfg.flag "json" then jsonError code e.message detail else ""}
  return commandError cfg code e.message

structure ProjectTree where
  tree : Graph.Tree
  selected : List String

def projectTree (loaded : Loaded) (command : String) (forcePeers := false)
    (forceScan := false) (allowVirtual := true) (prefixRoot := false) : IO (Except Result ProjectTree) := do
  let cfg := loaded.config
  let opts := graphOptions loaded
  let opts := if prefixRoot then {opts with root := loaded.paths.base cfg.isGlobal} else opts
  let opts := if forcePeers then {opts with legacyPeerDeps := false} else opts
  let targets ← match ← targets loaded false true with
    | .error err => return .error err
    | .ok values => pure values
  let lockOptions : Lockfile.Options := {requested := (cfg.string "lockfile-version").toNat?}
  let input ← if allowVirtual && cfg.flag "package-lock-only" then loadVirtual opts lockOptions
    else loadActual opts lockOptions forceScan (inventory := command == "rebuild" || command == "audit")
  match input with
  | .error e => return .error (graphError cfg command opts.root e)
  | .ok tree =>
    let selected := targets.filterMap fun target => do
      guard target.workspace.isSome
      let loc := Path.relative opts.root target.path
      guard (tree.nodes.contains loc)
      return loc
    return .ok ⟨tree, selected⟩

end Vnpm.Runtime
