import Vnpm.Install.Ci
import Vnpm.Install.Options
import Vnpm.Install.Diff
import Vnpm.Lifecycle.Policy

namespace Vnpm.Install.Command

open CLI Config Graph Resolver

def dry (cfg : Layers) (cmd : String) :=
  cmd == "find-dupes" || cfg.flag "dry-run"

def dedupe (cmd : String) := cmd == "dedupe" || cmd == "find-dupes"

def lockConflict (globalMode only : Bool) := globalMode && only

/-- Commands that explicitly build an ideal tree before calling reify.
    The strict flag triggers the build even if script review is bypassed. -/
def preflight (cmd : String) : Bool := ["install", "ci", "update"].contains cmd

def earlyGlobalLock (cfg : Layers) (cmd : String) : Bool :=
  lockConflict cfg.isGlobal (cfg.flag "package-lock-only") &&
    !(preflight cmd && cfg.flag "strict-allow-scripts")

def globalLock : Graph.Error :=
  ⟨"ESHRINKWRAPGLOBAL","cannot generate lockfile for global packages"⟩

def validate (cfg : Layers) (doc : CommandDoc) (args : List String) : Option CLI.Result := Id.run do
  let cmd := doc.path
  if cmd == "ci" then
    if cfg.isGlobal then return some (commandError cfg "ECIGLOBAL" "`npm ci` does not work for global packages")
    for flag in ["allow-unused-patches", "ignore-patch-failures"] do
      if (cfg.read .cli flag).isSome then
        return some (commandError cfg "ECIPATCHFLAG" ("The --" ++ flag ++ " flag is not allowed with `npm ci`."))
  if dedupe cmd && cfg.isGlobal then
    return some (commandError cfg "EDEDUPEGLOBAL" "`npm dedupe` does not work in global mode.")
  if cmd == "install" && cfg.isGlobal && args.any (·.isEmpty) then return some (usageError cfg doc)
  if cmd == "uninstall" && !cfg.isGlobal && args.isEmpty then
    return some (commandError cfg "" "Must provide a package name to remove")
  if cmd != "patch" && Lifecycle.Policy.projectConflict cfg then
    return some (commandError cfg "EALLOWSCRIPTS" Lifecycle.Policy.projectMessage)
  if earlyGlobalLock cfg cmd then
    return some (commandError cfg globalLock.code globalLock.message)
  return none

def repeated (size : Nat) : Bool := decide (1 < size)

def addName (counts : Std.HashMap String Nat) (name : String) :=
  counts.insert name (counts.getD name 0 + 1)

def multiplicities (names : List String) := names.foldl addName {}

/-- Keep first occurrence order, independently of the order in which a
    second occurrence was encountered or how the hash map is laid out. -/
def duplicateNames (names : List String) : List String :=
  let counts := multiplicities names
  names.eraseDups.filter fun key => repeated (counts.getD key 0)

def duplicates (t : Tree) : List String := duplicateNames (t.all.map (·.name))

def warning (cfg : Layers) (key message : String) : String :=
  let key := paint cfg.logColor "94" "39" key
  String.join <| (message.splitOn "\n").map fun s => logLines cfg "warn" (key ++ if s.isEmpty then "" else " " ++ s)

def initial (cfg : Layers) (cmd : String) : String :=
  if cmd == "update" && (cfg.string "depth").toNat?.any (· > 0) then
    warning cfg "update" ("The --depth option no longer has any effect. See RFC0019.\n" ++
      "https://github.com/npm/rfcs/blob/latest/implemented/0019-remove-update-depth-option.md")
  else ""

def binRoot (t : Tree) (n : Node) : Option String := do
  let loc ← n.parent
  if n.globalTop then return Path.absolute t.opts.root "../bin"
  let parent ← t.node? loc
  return Path.absolute parent.path "node_modules/.bin"

def binFiles (t : Tree) (n : Node) : List (String × String) := Id.run do
  let some base := binRoot t n | return []
  return (Package.bins n.pkg).map fun (name, path) =>
    (Path.absolute base name, Path.absolute n.path path)

def filters (cfg : Layers) (actual ideal : Tree) (change : Requests.Change) (s : Settings) : List String :=
  let top := fun name => Location.dependency "" name
  if cfg.isGlobal then ((s.explicit.map Prod.snd) ++ change.remove).map top
  else
    let enabled := cfg.get "workspaces" != some (.flag false)
    let root := Diff.includeRootDeps enabled change.includeRoot (!change.workspaces.isEmpty)
    let members := if enabled then change.workspaces.map top else []
    let fromRoot := fun (t : Tree) => ((t.edgesOut "").filter (·.kind != .workspace)).filterMap (·.dest)
    members ++ if root then fromRoot ideal ++ fromRoot actual else []

end Vnpm.Install.Command
