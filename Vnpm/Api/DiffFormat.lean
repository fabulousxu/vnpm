import Vnpm.Api.Protocol
import Vnpm.Diff.Format

namespace Vnpm.Api.DiffFormat

/-- shouldPrintPatch receives diffText only in direct calls. The library's
    formatDiff calls it with the filename alone, as does Diff.filePatch. -/
def printable (name : String) (force : Bool) := force || Diff.textFile name

def classify : Json → Result
  | .arr [.str name, .bool force] => .ok (.bool (printable name force))
  | _ => .error invalid

def options : Json → Except Error Diff.Options
  | .arr [.str lines,.bool space,.bool color,.bool names,.bool noPrefix,
      .str src,.str dest,.str tag] => do
    let some count := lines.toInt? | throw invalid
    return ⟨count,space,color,names,noPrefix,src,dest,tag⟩
  | _ => .error invalid

def side : Json → Except Error (Option Diff.File)
  | .null => .ok none
  | .arr [.str content,.str mode] => .ok (some ⟨content,mode,none⟩)
  | .arr [.bool id,.str mode] => .ok (some ⟨"",mode,some id⟩)
  | _ => .error invalid

def pair : Json → Except Error Diff.Pair
  | .arr [.str name,a,b] => do return ⟨name,← side a,← side b⟩
  | _ => .error invalid

def errorFor (message : String) : Error :=
  if message == Diff.bufferError then {name := "TypeError",message} else {code := "EDIFF",message}

def render (opts : Diff.Options) (a b : String) (files : List Diff.Pair) : Result :=
  match Diff.format opts a b files with
  | .ok output => .ok (.str output)
  | .error message => .error (errorFor message)

def format : Json → Result
  | .arr [raw,.str a,.str b,.arr rows] => do
    let opts ← options raw
    render opts a b (← rows.mapM pair)
  | _ => .error invalid

end Vnpm.Api.DiffFormat
