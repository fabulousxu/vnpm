import Vnpm.Api.Protocol
import Vnpm.Package.Format
import Vnpm.Data.JsonError

namespace Vnpm.Api.Document

open Package

/-- JS performs JSON.parse to preserve its number and object semantics.
    The document is never reserialized to inspect the original whitespace. -/
def read : Json → Result
  | .arr [.str raw,.bool true] =>
    let style := rawLayout raw
    .ok (.arr [.str style.newline,.str style.indent])
  | .arr [.str raw,.bool false] =>
    let pos := (JsonError.original raw).1
    .ok (.arr [.num ⟨pos,0⟩,.str (JsonError.describe raw)])
  | _ => .error invalid

inductive Target where
  | absent
  | present (regular single : Bool)
  deriving Repr, BEq

inductive Action where
  | create | update
  deriving Repr, BEq

def unsafeFile : Error := {code := "EUNSAFEFILE", message := "Expected a single regular file"}
def stale : Error := {code := "ESTALE", message := "File changed since it was read"}

def guardTarget (current : Target) (expected identity contents : Bool) : Except Error Action :=
  match current with
  | .absent => if expected then .error stale else .ok .create
  | .present file single =>
    if !file || !single then .error unsafeFile
    else if expected && !(identity && contents) then .error stale
    else .ok .update

def outputSize (newline encoded : String) :=
  let lf := encoded.foldl (fun n c => if c == '\n' then n + 1 else n) 0
  encoded.utf8ByteSize - lf + (lf + 1) * newline.utf8ByteSize

def prepare (current : Target) (expected identity contents : Bool)
    (newline encoded : String) : Result := do
  let action ← guardTarget current expected identity contents
  if outputSize newline encoded > limit then throw tooLarge
  let data := lineEndings newline encoded
  if data.utf8ByteSize > limit then throw tooLarge
  return .arr [.bool (action == .create),.str data]

def write : Json → Result
  | .arr [info,.bool expected,.bool identity,.bool contents,.str newline,.str encoded] => do
    let target ← match info with
      | .null => pure Target.absent
      | .arr [.bool file,.bool single] => pure (Target.present file single)
      | _ => throw invalid
    prepare target expected identity contents newline encoded
  | _ => .error invalid

end Vnpm.Api.Document
