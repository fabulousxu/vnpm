import Vnpm.Api.Archive

namespace Vnpm.Api.PackReceipt

open Integrity

/-- A local measurement is independent of public integrity metadata.
    The latter can be null, contain alternatives, or use a weaker hash. -/
def pin (digest : String) : Hash := ⟨.sha512,digest,""⟩

def inspect (manifest : Except String Json) (first : Hash) : Wire.Reply :=
  match manifest with
  | .error message => .error {code := "TAR_BAD_ARCHIVE",message}
  | .ok pkg =>
    if first.alg == .sha512 && !first.digest.isEmpty then
      .ok {metadata := .arr [pkg,.str first.digest]}
    else .error invalid

def changed : Api.Error :=
  {code := "EINTEGRITY",message := "Package archive changed after reading its manifest"}

def release (digest : String) (data : ByteArray) (second : Hash) : Wire.Reply :=
  if digest.isEmpty then .error invalid
  else
    match accept [pin digest] data second with
    | .error _ => .error changed
    | .ok verified => .ok ⟨.str verified.measured.render,verified.data⟩

end Vnpm.Api.PackReceipt
