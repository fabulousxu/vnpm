import Vnpm.Config.Paths
import Vnpm.Config.WorkspaceKey
import Vnpm.Config.WorkspaceDisk
import Vnpm.Data.PathGlob
import Vnpm.Data.Json

namespace Vnpm.Workspaces

open Config

structure Patterns where
  positive : List String := []
  negative : List String := []
  deriving Repr, BEq, Inhabited

def classify (raw : String) : Bool × String :=
  let bangs := (raw.takeWhile (· == '!')).toString.length
  let source := (raw.drop bangs).toString
  let source := if source.startsWith "./" then (source.drop 1).toString else source
  let pattern := (source.dropWhile (· == '/')).toString
  (bangs % 2 == 1, pattern)

/-- A later inclusion can withdraw an earlier exclusion. npm advances
    its index after a deletion, so the next exclusion is retained. -/
def reinclude : List (String × Bool) → List String
  | [] => []
  | (_,true) :: next :: rest => next.1 :: reinclude rest
  | [(_,true)] => []
  | (pattern,false) :: rest => pattern :: reinclude rest

def withdraw (prior : List String) (pattern : String) : List String :=
  reinclude (prior.map fun s => (s, Pattern.test s pattern))

private def add (patterns : Patterns) (raw : String) : Patterns :=
  let (negated, pattern) := classify raw
  if negated then
    { patterns with negative := patterns.negative ++ [pattern] }
  else
    ⟨patterns.positive ++ [pattern], withdraw patterns.negative pattern⟩

def compile (raw : List String) : Patterns :=
  let p := raw.foldl add {}
  { p with positive := p.positive.filter fun s => !p.negative.any (Pattern.test · s) }

def configCode (why : String) : String :=
  if why == "workspaces config expects an Array" then "EWORKSPACESCONFIG" else ""

def patterns (pkg : Json) : Except String Patterns := do
  let some value := pkg.get? "workspaces" | return {}
  if value == .null then throw "Cannot read properties of null (reading 'packages')"
  let declaration := match value.get "packages" with
    | .arr entries => Json.arr entries
    | _ => value
  let .arr entries := declaration | throw "workspaces config expects an Array"
  let inputs ← entries.mapM fun entry => do
    if entry == .null then throw "Cannot read properties of null (reading 'match')"
    let .str text := entry | throw "pattern.match is not a function"
    return text
  return compile inputs

/-- A virtual tree matches the original lockfile keys without a filesystem
    walk. Keep the package order within each declaration and retain the
    first position if a key is matched by more than one expression. -/
def Patterns.virtual (p : Patterns) (keys : List String) : List String :=
  let excludes := "**/node_modules/**" :: p.negative
  let candidates := keys.filter (fun key => !excludes.any (Pattern.test · key))
  (p.positive.flatMap (fun rule => candidates.filter (Pattern.test rule ·))).eraseDups

/-- Inverting a Map preserves the first position and the last value for
    each workspace name. The on-disk duplicate error is separate. -/
def byName {α β : Type} [BEq α] [Hashable α] (members : List (α × β)) : List (α × β) :=
  let paths := Std.HashMap.ofList members
  (members.map Prod.fst).eraseDups.filterMap fun name => paths[name]?.map (name, ·)

structure DiskPlan where
  initial : List Pattern.State
  negative : List Pattern.State
  groups : List (List Pattern.State)

def Patterns.plan (rules : Patterns) : DiskPlan :=
  ⟨rules.positive.flatMap Pattern.walk, rules.negative.flatMap Pattern.compile,
    rules.positive.map Pattern.orderStates⟩

def DiskPlan.includes (plan : DiskPlan) (target : String) : Bool :=
  let components := Pattern.split target
  !components.contains "node_modules" && !components.contains ".." &&
    Pattern.directory plan.initial target && !Pattern.ignores plan.negative target

def Patterns.includes (p : Patterns) (target : String) : Bool :=
  p.plan.includes target

/-- Glob sorts all candidates before declaration priorities are applied.
    A candidate can be placed early by a partial match on an earlier rule. -/
def DiskPlan.grouped (plan : DiskPlan) (sorted : List String) : List String :=
  let allowed := sorted.filter plan.includes
  (plan.groups.flatMap fun rules => allowed.filter (Pattern.orderedBy rules ·)).eraseDups

def Patterns.order (p : Patterns) (paths : List String) : List String :=
  p.plan.grouped (Collate.sortBy paths id)

structure Member where
  name : Key
  path : String
  deriving Repr, DecidableEq

def folderName (path : String) : String :=
  let words := (Path.components path).reverse
  let base := words.headD ""
  let parent := words.tail.headD ""
  if parent.startsWith "@" then parent ++ "/" ++ base else base

def member (path : String) (pkg : Json) : Member :=
  ⟨Key.child path (folderName path) pkg, path⟩

def conflictGroups (groups : List (String × List String)) : String := Id.run do
  let mut messages := ["must not have multiple workspaces with the same name"]
  for (name, paths) in groups do
    if paths.length > 1 then
      messages := messages ++ [s!"package '{name}' has conflicts in the following paths:"] ++
        paths.map ("    " ++ ·)
  return String.intercalate "\n" messages

def conflicts (members : List Member) : String :=
  conflictGroups ((members.map Member.name).eraseDups.map fun name =>
    (name.render, (members.filter (·.name == name)).map Member.path))

def validate (members : List Member) : Except String (List Member) :=
  if (members.map Member.name).Nodup then .ok members else .error (conflicts members)

def enabled (cfg : Layers) : Bool :=
  !cfg.isGlobal && cfg.read .cli "workspaces" != some (.flag false) &&
    (cfg.read .cli "prefix").isNone

def promote (localDir root : String) (members : List Member) : Option String :=
  if members.any (·.path == localDir) then some root else none

def implicitLayer (defaults : Layer) (localDir : String) : Layer :=
  { defaults with bindings := ("workspace", .text localDir) :: defaults.bindings }

end Vnpm.Workspaces
