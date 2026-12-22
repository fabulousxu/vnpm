import Vnpm.Api.PackInput
import Vnpm.Api.PackGitPrepare

namespace Vnpm.Api.DiffSource

open Package Registry.SourcePolicy Lifecycle

/-- The first read is a root manifest lookup. Unlike libnpmpack, the
    directory case has no override of the caller's source policy. -/
def request (ctx : Spec.Context) (s : Spec.Result) (policy : Json) : Result := do
  Pack.permission s policy true false
  if !PackInput.replay ctx s then throw invalid
  return PackInput.describe s true false

def prepare (i : PackInput.Input) (policy : Json) : Result := do
  request (PackInput.context i) (← PackInput.parse i) policy

def input : Json → Result
  | .arr [.str cwd,.str home,.str base,.null,.str raw,.obj policy] =>
    prepare ⟨cwd,home,base,none,raw⟩ (.obj policy)
  | .arr [.str cwd,.str home,.str base,.str name,.str raw,.obj policy] =>
    prepare ⟨cwd,home,base,some name,raw⟩ (.obj policy)
  | _ => .error invalid

/-- Only a registry tarball is entitled to the remote URL exception.
    Neither a registry nor a Git manifest can nominate a local directory. -/
def target (s : Spec.Result) (raw : String) (source : String) : Bool :=
  match source with
  | "registry" | "remote" => s.type == "remote" && s.fetch? == some raw
  | "directory" | "file" =>
    s.type == source && s.fetch? == some raw && Pack.absolute raw
  | "git" => s.type == "git"
  | _ => false

def denied : Error := {code := "EDIFFSOURCE",message := "Invalid resolved diff source"}

def scripts (ctx : Spec.Context) (dir : String) (settings : Json) : Prepare.Policy :=
  {PackGitPrepare.access ctx.home settings with ctx,direct := [dir]}

def transfer (ctx : Spec.Context) (s : Spec.Result) (raw source : String) (policy settings : Json)
    (root : Bool) : Result := do
  if !target s raw source then throw denied
  Pack.permission s policy root (source == "registry")
  let hooks := s.type == "directory" && Prepare.allowed (scripts ctx raw settings) raw
  return Pack.describe s (!hooks) false

def resolve : Json → Result
  | .arr [.str cwd,.str home,.str raw,.str source,.obj policy,.obj settings,.bool root] => do
    let i : PackInput.Input := ⟨cwd,home,"",none,raw⟩
    transfer (PackInput.context i) (← PackInput.parse i) raw source (.obj policy) (.obj settings) root
  | _ => .error invalid

end Vnpm.Api.DiffSource
