import Vnpm.Api.ExecMatch

namespace Vnpm.Api.ExecSearch

open Exec

def initial : Json → Result
  | .arr [.str cmd,.arr argv,.arr pkgs] => do
    let some args := argv.mapM Json.string? | throw invalid
    let some inputs := pkgs.mapM Json.string? | throw invalid
    return .arr [.bool (immediate cmd args inputs),.bool (swap args inputs)]
  | _ => .error invalid

def directory : Json → Except Error (Option String)
  | .null => .ok none
  | .str path => .ok (some path)
  | _ => .error invalid

def lookup : Json → Result
  | .arr [.str cwd,.str home,.arr argv,.arr pkgs,project,binary] => do
    if !Pack.absolute cwd || !Pack.absolute home then throw invalid
    let some args := argv.mapM Json.string? | throw invalid
    let some inputs := pkgs.mapM Json.string? | throw invalid
    let choice := search args inputs (← directory project) (← directory binary)
    let names ← (choice.packages.mapM (canonical ⟨cwd,home⟩)).mapError fun e =>
      {code := e.code, message := e.message}
    return .arr [(choice.direct.map Json.str).getD .null,.arr (names.map Json.str),
      .bool choice.replace,.bool choice.own]
  | _ => .error invalid

end Vnpm.Api.ExecSearch
