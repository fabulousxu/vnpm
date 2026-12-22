import Vnpm.Api.ExecCache
import Vnpm.Arborist.Plan
import Vnpm.Registry.Address
import Vnpm.Lifecycle.Reify

namespace Vnpm.Api.ExecJob

open Config Arborist

structure Job where
  key : Json
  dir : String
  cache : String
  add : List String
  input : Json

def usable (dir : String) : Bool := Pack.absolute dir && dir != "/"

def approved : Json → Bool
  | .bool true => true
  | _ => false

def valid (j : Job) :=
  usable j.dir && usable j.cache && !j.add.isEmpty &&
    j.add.all (fun s => !s.isEmpty && ExecCache.clean s)

def read : Json → Except Error Job
  | .arr [key,.str dir,.str cache,.arr xs,input@(.obj _)] => do
    let _ ← ExecCache.key key
    let some add := xs.mapM Json.string? | throw invalid
    let j : Job := ⟨key,dir,cache,add,input⟩
    if !valid j then throw invalid
    else if approved (input.get "audit") then
      throw {code := "ENOTSUP",message := "The npx cache transport does not support audit submissions"}
    else return j
  | _ => .error invalid

/-- An npx install is always local, owns its target directory and must
    persist what the user requested even with inherited dry-run settings. -/
def fields := ["registry","defaultTag","offline","preferOffline","preferOnline","replaceRegistryHost",
  "before","installLinks","binLinks","strictAllowScripts","foregroundScripts","scriptShell",
  "ignoreScripts","packageLock","lockfileVersion","savePrefix","formatPackageLock","omit",
  "installStrategy","legacyPeerDeps","strictPeerDeps","preferDedupe","includeStaged","engineStrict",
  "omitLockfileRegistryResolved","cpu","os","libc","force"]

def options (j : Job) : Options :=
  let controlled := [("path",.str j.dir),("cache",.str j.cache),("add",.arr (j.add.map Json.str)),
    ("audit",.bool false),("save",.bool true),("dryRun",.bool false),("packageLockOnly",.bool false),
    ("global",.bool false),("ignoreExtension",.bool true),
    ("dangerouslyAllowAllScripts",.bool (approved (j.input.get "dangerouslyAllowAllScripts")))]
  ⟨none,[],"silent",false,.null,none,.obj (controlled ++ j.input.fields.filter (fields.contains ·.1))⟩

def sourceFields := ["allow-directory","allow-file","allow-git","allow-registry","allow-remote"]

def sources (input : Json) : Bindings :=
  sourceFields.filterMap fun key => do
    let value ← (input.get (Options.camel key)).string?
    return (key,.text value)

def registries (input : Json) : Bindings :=
  (input.get "registries").fields.filterMap fun (key,val) => do
    guard (key.startsWith "@" && key.endsWith ":registry")
    let url ← val.string?
    let target ← Registry.Address.parse url
    guard (url == target.format && target.query.isEmpty)
    return (key,.text url)

def configuration (j : Job) (cfg : Layers) : Layers :=
  Exec.cacheOptions (Exec.setOptions cfg (registries j.input ++ sources j.input)) false

def entries (j : Job) : Json.Fields :=
  (j.input.get "allowScripts").fields.filter fun (_,v) =>
    match v with
    | .bool _ => true
    | _ => false

def access (j : Job) : Lifecycle.Reify.Access :=
  Lifecycle.Reify.cacheAccess {entries := entries j}

/-- The solver creates a target before placing its directory link.
    Arborist exposes the link before the target in that insertion pair.
    Existing nodes elsewhere in the inventory keep their positions. -/
def linkPair (target link : Graph.Node) :=
  !target.isRoot && target.isTop && link.link == some target.location

def inventory : List Graph.Node → List Graph.Node
  | [] => []
  | [n] => [n]
  | a :: b :: rest =>
    if linkPair a b then b :: a :: inventory rest
    else a :: inventory (b :: rest)

/-- The internal location used for installation is a file URL. A direct
    Arborist node exposes pacote's absolute location and relative origin. -/
def node (root : String) (n : Graph.Node) : Graph.Node := Id.run do
  let some path := (n.pkg.text "_resolved").dropPrefix? "file:" | return n
  let dir := path.toString
  unless Pack.absolute dir && !n.isLink && !n.isRoot do return n
  let pkg := n.pkg.set "_resolved" (.str dir)
  return {n with pkg := pkg.set "_from" (.str ("file:" ++ Path.relative root dir))}

def project (t : Graph.Tree) : Json :=
  .arr ((inventory t.all).map fun n => ExecMatch.project (node t.opts.root n))

/-- Only an explicit write operation can hand off to the transaction.
    Invalid requests fail before cache setup or transport selection. -/
inductive Operation where
  | ideal
  | reify
  deriving DecidableEq

def operation : String → Option Operation
  | "exec.ideal" => some .ideal
  | "exec.reify" => some .reify
  | _ => none

/-- The observer may see recoverable optional fetch failures before the
    failure that actually aborts a build. Give the latter precedence. -/
structure Causes where
  solver : Option Error := none
  strict : Option Error := none
  child : Option Error := none
  download : Option Error := none

def Causes.choose (c : Causes) (fallback : Error) : Error :=
  (c.solver <|> c.strict <|> c.child <|> c.download).getD fallback

end Vnpm.Api.ExecJob
