import Vnpm.Api.ExecCache
import Vnpm.Api.PackGitNetwork
import Vnpm.Api.PackGitRetry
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

namespace Git

open Package GitSource

/-- The key records the user's package strings. The add list comes from
    the manifest selected on a miss and can contain normalized spellings.
    A cache hit, an unrelated old dependency or an ideal-tree probe alone
    cannot authorize a new repository. -/
def requested (op : Operation) (packages add : List String) (raw origin : String) : Bool :=
  decide (op = .reify) && packages.contains raw && add.contains origin

def repo? (dir raw : String) : Option Spec.Git := do
  let spec ← (Spec.parse ⟨dir,"/"⟩ raw).toOption
  let .git git := spec.source | none
  return GitHosted.transport git

structure Grant where
  source : Spec.Git
  pinned : Spec.Git
  inspection : GitRemote.Inspection

def accepts (a : Grant) (g : Spec.Git) : Bool :=
  decide (g = a.source ∨ g = a.pinned)

def confirmed (g : Spec.Git) (sha : GitSource.Id) (address : String) : Bool :=
  verify (g.attrs.commit.getD "") sha && scopedAddress g sha (rawFolder g.attrs) == address

def grant? (op : Operation) (packages : List String) (j : Job) (item : Json) : Option Grant := do
  let .arr [.str raw,.str address,mode,params] := item | none
  let s ← (Spec.parse ⟨j.dir,"/"⟩ raw).toOption
  guard (requested op packages j.add raw (Pack.origin s))
  let .git git := s.source | none
  let g := GitHosted.transport git
  let .ok (.fetch endpoint) := GitRemote.repositoryRoute false g | none
  let observed ← repo? j.dir address
  let sha ← observed.attrs.commit.bind id?
  guard (confirmed g sha address)
  -- Derive the install address separately: npm keeps the directory on
  -- the inspected manifest but drops it for an implicit #path: selector.
  let pinned ← repo? j.dir (scopedAddress g sha (installFolder g.attrs))
  guard (pinned.fetch == g.fetch && pinned.attrs.commit == some sha.text &&
    rawFolder pinned.attrs == installFolder g.attrs)
  let hint ← (PackGitNetwork.hint mode).toOption
  let sourceHint ← (PackGitNetwork.hint (params.get "sourceHint")).toOption
  let shallow ← (PackGitNetwork.shallow endpoint (params.get "shallow")).toOption
  let retry ← (PackGitRetry.plan (params.get "retry")).toOption
  let agent := if endpoint.transport.shell then (j.input.get "gitAgent").string? else none
  let ca := if endpoint.transport == .https then (params.get "ca").string? else none
  guard (ca.all fun path => path.isEmpty || (Pack.absolute path && Registry.Http.safeValue path))
  return ⟨g,pinned,⟨sha,hint,sourceHint,shallow,retry.delays,retry.limit,agent,ca⟩⟩

def grants (op : Operation) (j : Job) : List Grant :=
  match ExecCache.key j.key with
  | .error _ => []
  | .ok k => (j.input.get "gitManifests").items.filterMap (grant? op k.packages j)

def lookup (entries : List Grant) (git : Spec.Git) : Option GitRemote.Inspection :=
  (entries.find? (accepts · git)).map (·.inspection)

end Git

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
