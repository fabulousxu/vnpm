import Vnpm.Api.Wire
import Vnpm.Integrity.Check

namespace Vnpm.Api.Archive

open Integrity

def failure (error : Integrity.Error) : Api.Error :=
  {code := error.code, message := error.message}

def algorithm (claim : Option String) : Except Api.Error Algorithm :=
  match claim with
  | none => .ok .sha512
  | some text => match strongest (Integrity.parse text) with
    | some alg => .ok alg
    | none => .error (failure Integrity.invalid)

def checked (claim : Option String) (data : ByteArray) (actual : Hash) : Wire.Reply :=
  match claim with
  | none => .ok ⟨.str actual.render,data⟩
  | some text =>
    match accept (Integrity.parse text) data actual with
    | .error e => .error (failure e)
    | .ok v => .ok ⟨.str v.measured.render,v.data⟩

end Vnpm.Api.Archive
