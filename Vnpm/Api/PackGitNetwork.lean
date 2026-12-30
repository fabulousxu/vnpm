import Vnpm.Api.PackGitStore

namespace Vnpm.Api.PackGitNetwork

open Package PackGit

structure Job where
  source : Source
  endpoint : GitRemote.Endpoint
  cache : String
  rules : String
  picker : Registry.Pick.Options
  ca : String
  hint : GitRemote.Clone

def denied : Api.Error :=
  {code := "ENOTCACHED",message := "Cannot fetch remote Git repository in offline mode"}

def select (s : Source) (offline : Bool) : Except Api.Error GitRemote.Endpoint :=
  match GitRemote.repositoryRoute offline (GitHosted.transport s.git) with
  | .error .offline => .error denied
  | .ok (.fetch u) => .ok u
  | _ => .error unsupported

def selection : GitRemote.Clone → Json
  | .mirror => .null
  | .bare => .str ""
  | .branch ref => .str ref

def hint : Json → Except Api.Error GitRemote.Clone
  | .null => .ok .mirror
  | .str ref =>
    if ref.isEmpty then .ok .bare
    else if GitSource.safeRef ref then .ok (.branch ref)
    else .error unsupported
  | _ => .error invalid

def network (s : Source) (offline : Bool) (ca cache rules : String)
    (picker : Registry.Pick.Options) (mode : GitRemote.Clone) : Except Api.Error Job := do
  PackStore.location cache
  let u ← select s offline
  if s.pinned.isNone && (s.root || PackGitStore.pinned s.git) &&
      (ca.isEmpty || (Pack.absolute ca && Registry.Http.safeValue ca)) then
    return ⟨s,u,cache,rules,picker,ca,mode⟩
  throw unsupported

def request : Json → Except Api.Error Job
  | .arr [data,.str cache,.str rules,.obj opts,.bool offline,.str ca,mode] => do
    network (← read data) offline ca cache rules (← PackPick.settings (.obj opts)) (← hint mode)
  | _ => .error invalid

structure Transfer where
  job : Job
  shallow : Bool
  reuse : Bool

def defaults := ["github.com","gist.github.com","gitlab.com","bitbucket.com","bitbucket.org"]

def shallow (u : GitRemote.Endpoint) : Json → Except Api.Error Bool
  | .bool b => .ok b
  | .null => .ok (defaults.contains u.authority)
  | _ => .error invalid

/-- A successful hosted archive lookup may have preceded an ordinary
    Git read. Only reuse a hint when a ref list was actually fetched. -/
def transfer (j : Job) (value : Json) (seen : Bool) : Except Api.Error Transfer := do
  let depth ← shallow j.endpoint value
  return ⟨j,depth,!j.source.root && seen⟩

def dispatch : Json → Except Api.Error Transfer
  | .arr [data,value,.bool seen] => do transfer (← request data) value seen
  | _ => .error invalid

def confirm (job : Job) (id : GitSource.Id) (raw : String) : Except Api.Error String := do
  let .ok spec := Spec.parse ⟨"/",job.source.home⟩ raw | throw unsupported
  let .git g := spec.source | throw unsupported
  let .ok (.fetch u) := GitRemote.repositoryRoute false (GitHosted.transport g) | throw unsupported
  if u.url == job.endpoint.url && GitSource.folder g.attrs == some job.source.subdir &&
      g.attrs.commit == some id.text && g.attrs.range.isNone then return raw
  throw unsupported

def metadata (job : Job) (refs : List GitSource.Ref) (id : GitSource.Id) (pkg : Json) : Wire.Reply := do
  let resolved ← confirm job id (PackGitStore.target job.source id)
  return {metadata := .obj ([("resolved",.str resolved),("claim",pkg.get "_integrity"),
    ("sourceHint",selection (GitRemote.sourceDiscovery refs job.source.git id)),
    ("hint",selection (GitRemote.discovery refs id.text false))] ++ PackGitStore.commandFields pkg)}

end Vnpm.Api.PackGitNetwork
