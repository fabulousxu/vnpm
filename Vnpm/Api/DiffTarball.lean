import Vnpm.Api.Pack
import Vnpm.Diff.Plan
import Vnpm.Archive.Installed

namespace Vnpm.Api.DiffTarball

open Package

def installation (top : String) (s : Spec.Result) : Option String :=
  match s.source with
  | .path p =>
    if !p.archive && Pack.absolute p.fetch && Diff.installedPath top p.fetch then some p.fetch
    else none
  | _ => none

def registry (ctx : Spec.Context) (origin : String) :=
  !origin.isEmpty && (Spec.parse ctx origin).toOption.any (·.registry)

def route : Json → Result
  | .arr [.str cwd,.str home,.str top,.str raw,.str origin] => do
    if !Pack.absolute cwd || !Pack.absolute home || !Pack.absolute top ||
        raw.contains '\x00' then throw invalid
    let ctx := Spec.Context.mk cwd home
    let spec ← (Spec.parse ctx raw).mapError fun e => {code := e.code,message := e.message}
    return .arr [((installation top spec).map Json.str).getD .null,.bool (registry ctx origin)]
  | _ => .error invalid

structure Job where
  dir : String
  pkg : Json

def installed (top dir : String) (bins : Json) : Except Error Job :=
  match Spec.parse ⟨"/","/"⟩ dir with
  | .error _ => .error invalid
  | .ok s =>
    if Pack.absolute top && Pack.absolute dir && installation top s == some dir then
      let value := match bins with
        | .str path => Json.obj [("bin",.str path)]
        | _ => bins
      .ok ⟨dir,.obj [("bin",value)]⟩
    else .error invalid

def job : Json → Except Error Job
  | .arr [.str top,.str dir,bins] => installed top dir bins
  | _ => .error invalid

def noPaths : Error := {name := "TypeError",message := "no paths specified to add to archive"}

def emit (files : Array Vnpm.Archive.Installed.Member) (bound : Nat) : Wire.Reply :=
  if files.isEmpty then .error noPaths
  else match Vnpm.Archive.Installed.write files bound with
    | .error message => .error {code := "EDIFFPACK",message}
    | .ok bytes => .ok ⟨.null,bytes⟩

end Vnpm.Api.DiffTarball
