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
  match GitRemote.route offline (GitHosted.transport s.git) with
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

def confirm (job : Job) (id : GitSource.Id) (raw : String) : Except Api.Error String := do
  let .ok spec := Spec.parse ⟨"/",job.source.home⟩ raw | throw unsupported
  let .git g := spec.source | throw unsupported
  let .ok (.fetch u) := GitRemote.route false (GitHosted.transport g) | throw unsupported
  if u.url == job.endpoint.url && GitSource.folder g.attrs == some job.source.subdir &&
      g.attrs.commit == some id.text && g.attrs.range.isNone then return raw
  throw unsupported

def metadata (job : Job) (refs : List GitSource.Ref) (id : GitSource.Id) (pkg : Json) : Wire.Reply := do
  let resolved ← confirm job id (PackGitStore.target job.source id)
  return {metadata := .obj [("name",pkg.get "name"),("version",pkg.get "version"),
    ("resolved",.str resolved),("claim",pkg.get "_integrity"),
    ("hint",selection (GitRemote.discovery refs id.text false))]}

end Vnpm.Api.PackGitNetwork
