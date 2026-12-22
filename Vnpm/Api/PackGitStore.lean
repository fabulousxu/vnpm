import Vnpm.Api.PackGit
import Vnpm.Api.PackPick

namespace Vnpm.Api.PackGitStore

open Package PackGit

structure Job where
  source : Source
  dir : String
  cache : String
  rules : String
  picker : Registry.Pick.Options

def pinned (git : Spec.Git) : Bool :=
  git.attrs.range.isNone && (git.attrs.commit.bind GitSource.id?).isSome

def localStore (s : Source) (cache rules : String) (picker : Registry.Pick.Options) :
    Except Api.Error Job := do
  PackStore.location cache
  let some dir := GitSource.localRepo (GitHosted.transport s.git) | throw unsupported
  if Pack.absolute dir && dir != "/" && s.pinned.isNone && (s.root || pinned s.git) then
    return ⟨s,dir,cache,rules,picker⟩
  throw unsupported

def request : Json → Except Api.Error Job
  | .arr [data,.str cache,.str rules,.obj opts] => do
    localStore (← read data) cache rules (← PackPick.settings (.obj opts))
  | _ => .error invalid

/-- Resolving a ref must preserve the selected directory, even when a
    non-literal revision is replaced by a commit ID. -/
def target (s : Source) (id : GitSource.Id) : String :=
  GitSource.scopedAddress s.git id s.subdir

def matchesStore (job : Job) (id : GitSource.Id) (g : Spec.Git) : Bool :=
  GitSource.localRepo (GitHosted.transport g) == some job.dir &&
  GitSource.folder g.attrs == some job.source.subdir &&
  g.attrs.commit == some id.text && g.attrs.range.isNone

def confirm (job : Job) (id : GitSource.Id) (raw : String) : Except Api.Error String := do
  let .ok spec := Spec.parse ⟨"/",job.source.home⟩ raw | throw unsupported
  let .git g := spec.source | throw unsupported
  if matchesStore job id g then return raw
  throw unsupported

/-- Project only the user-visible fields used for selecting a package
    and a command. In particular a manifest cannot supply wire metadata. -/
def commandFields (pkg : Json) : Json.Fields :=
  pkg.fields.filter fun field => ["name", "version", "bin", "_id"].contains field.1

def metadata (job : Job) (id : GitSource.Id) (pkg : Json) : Wire.Reply := do
  let resolved ← confirm job id (target job.source id)
  return {metadata := .obj ([("resolved",.str resolved),("claim",pkg.get "_integrity")] ++
    commandFields pkg)}

def selection (doc : Json) (opts : Registry.Pick.Options) (wanted : String)
    (e : Registry.Pick.Error) : Api.Error :=
  let issue := PackPick.failure doc opts wanted e
  {code := e.code,message := e.message,details := [("pickIssue",issue),
    ("pickDoc",.obj (doc.fields.filter (fun field => field.1 == "name" || field.1 == "dist-tags")))]}

def missing (ref : String) : Api.Error :=
  {code := "EGIT",message := "The git reference could not be found",
   details := [("missingRef",.str ref)]}

end Vnpm.Api.PackGitStore
