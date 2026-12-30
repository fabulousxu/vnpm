import Vnpm.Api.PackRemote
import Vnpm.Archive.GitArchive

namespace Vnpm.Api.PackGit

open Package Vnpm.Archive.GitArchive

structure Source where
  spec : Spec.Result
  git : Spec.Git
  subdir : String
  home : String
  root : Bool
  preparation : Json
  retry : Json

def unsupported : Api.Error := {code := "EGIT",message := "Invalid or unsupported Git source"}

def accept (spec : Spec.Result) (root : Bool) (policy : Json) (home : String) :
    Except Api.Error Source := do
  let .git git := spec.source | throw unsupported
  Pack.authorize spec policy root false
  let some subdir := GitSource.folder git.attrs | throw unsupported
  if (GitRemote.repositoryRoute false (GitHosted.transport git)).isOk then
    return ⟨spec,git,subdir,home,root,policy.get "preparation",policy.get "gitRetry"⟩
  throw unsupported

def read : Json → Except Api.Error Source
  | .arr [.str cwd,.str home,.str raw,.obj policy,.bool root] => do
    if !Pack.absolute cwd || !Pack.absolute home || raw.contains '\x00' then throw invalid
    let s ← (Spec.parse ⟨cwd,home⟩ raw).mapError fun e => {code := e.code,message := e.message}
    accept s root (.obj policy) home
  | _ => .error invalid

def Source.pinned (s : Source) := fixed s.git s.spec.request.name

/-- The provider receives no assertion about the digest of the repacked
    npm archive. Its input bytes and the resulting tarball are distinct. -/
def provider (item : Fixed) : Registry.Download.Target :=
  {item.target with packageId := item.target.url, expected := none, cacheTarball := false}

def describe (s : Source) : Json :=
  let pin := s.pinned
  let value := (pin.map fun f => PackRemote.describe (provider f) .sha512).getD .null
  .obj [("from",.str (GitHosted.fromSpec s.git)),
    ("fetch",(s.git.fetch.map Json.str).getD .null),
    ("resolved",(pin.map fun f => .str f.target.packageId).getD .null),
    ("network",.bool (GitSource.localRepo (GitHosted.transport s.git)).isNone),
    ("target",value),("warnings",.arr (s.git.attrs.warnings.map Json.str))]

def plan (raw : Json) : Result := (read raw).map describe

structure Hosted where
  source : Source
  pin : Fixed
  cache : String
  rules : String

def hosted (s : Source) (cache rules : String) : Except Api.Error Hosted := do
  PackStore.location cache
  let some pin := s.pinned | throw unsupported
  return ⟨s,pin,cache,rules⟩

def request : Json → Except Api.Error Hosted
  | .arr [data,.str cache,.str rules] => do hosted (← read data) cache rules
  | _ => .error invalid

end Vnpm.Api.PackGit
