import Vnpm.Api.ConfigLoad
import Vnpm.Config.Workspaces

namespace Vnpm.Api.ConfigRoot

open Config

structure Search where
  cwd : String
  stop : Option String
  previous : Option String
  disabled : Bool
  deriving Repr

def parse : Json → Except Error Search
  | .arr [.str cwd,stop,previous,.bool disabled] => do
    if !cwd.startsWith "/" || cwd.contains '\x00' then throw invalid
    return ⟨cwd,← ConfigLoad.optional stop,← ConfigLoad.optional previous,disabled⟩
  | _ => .error invalid

def directories (s : Search) :=
  (Path.ancestors s.cwd).takeWhile (fun p => some p != s.stop)

structure Base where
  dir : Option String
  pkg : Option Bool
  candidates : List Marker
  deriving Repr

def locate (s : Search) (ms : List Marker) : Base :=
  match s.previous with
  | some dir => ⟨some dir,none,ms⟩
  | none =>
    match ms.dropWhile (!·.isProject) with
    | [] => ⟨none,none,[]⟩
    | m :: rest => ⟨some m.path,some m.packageFile,if s.disabled then [] else rest⟩

def output (b : Base) (status : Json) : Result :=
  .ok (.arr [(b.dir.map Json.str).getD .null,(b.pkg.map Json.bool).getD .null,status])

def file (global same : Bool) : Option String :=
  if global then some "(global mode enabled, ignored)"
  else if same then some "(same as \"user\" config, ignored)"
  else none

def project : Json → Result
  | .arr [.bool global,.bool same] => .ok (((file global same).map Json.str).getD .null)
  | _ => .error invalid

def promote (base root : String) (members : List Workspaces.Member) :=
  Workspaces.promote base root members

end Vnpm.Api.ConfigRoot
