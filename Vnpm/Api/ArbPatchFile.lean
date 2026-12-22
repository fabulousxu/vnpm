import Vnpm.Api.Protocol
import Vnpm.Patch.Apply

namespace Vnpm.Api.ArbPatchFile

/-- Pass structured hunks through the pure transport, without parsing the
    entire patch again for each file. Only exact line numbers may cross JS. -/
def encodeHunk (h : Patch.Hunk) : Json :=
  .arr [.num h.start,.arr (h.rows.toList.map Json.str)]

def encodeFile (f : Patch.File) : Json :=
  .arr [.str f.prior,.str f.next,.arr (f.hunks.toList.map encodeHunk)]

def decodeHunk : Json → Option Patch.Hunk
  | .arr [.num ⟨.ofNat n,0⟩,.arr rows] => do
    return ⟨n,(← rows.mapM Json.string?).toArray⟩
  | _ => none

def decodeFile : Json → Option Patch.File
  | .arr [.str prior,.str next,.arr hunks] => do
    return ⟨prior,next,(← hunks.mapM decodeHunk).toArray⟩
  | _ => none

def parse (text : String) : Result := do
  let files ← (Patch.parse text).mapError fun message => {message}
  if files.any (·.hunks.any fun h => h.start > SemVer.maxSafe) then throw invalid
  return .arr (files.toList.map encodeFile)

def operation : Patch.Kind → String
  | .create => "create"
  | .delete => "delete"
  | .modify => "modify"

def destination (t : Patch.Target) : Json :=
  .arr [.str (operation t.kind),.arr (t.path.parts.map Json.str)]

def failure (code file message : String) : Error :=
  {message,code,details := [("file",.str file)]}

/-- Validate on both requests. Do not accept a target selected by the host.
    An empty trailer is skipped. Subsequent file errors are observed after
    previous edits, while parse errors abort the entire operation. -/
def resolve (f : Patch.File) : Except Error (Option Patch.Target) :=
  (Patch.target f).mapError (failure "EPATCHUNSAFE" (Patch.label f))

def inspect (f : Patch.File) : Result := do
  let some t ← resolve f | return .null
  return destination t

def edit (f : Patch.File) (prior : Option String) : Result := do
  let some t ← resolve f | throw invalid
  let updated ← (Patch.update f t prior).mapError (failure "EPATCHFAILED" t.label)
  return (updated.map Json.str).getD .null

def plan : Json → Result
  | .arr [.str "parse",.str text] => parse text
  | .arr [.str "inspect",raw] => do
    let some f := decodeFile raw | throw invalid
    inspect f
  | .arr [.str "apply",raw,.null] => do
    let some f := decodeFile raw | throw invalid
    edit f none
  | .arr [.str "apply",raw,.str text] => do
    let some f := decodeFile raw | throw invalid
    edit f (some text)
  | _ => .error invalid

end Vnpm.Api.ArbPatchFile
