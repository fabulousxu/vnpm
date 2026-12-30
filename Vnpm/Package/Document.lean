import Vnpm.Data.JsonError
import Vnpm.Data.ManifestJson

namespace Vnpm.Package

structure Document where
  path : String
  raw : String
  content : Json
  deriving Repr, BEq

def decode (path raw : String) : Except String Document :=
  match ManifestJson.parseFile raw with
  | .error _ => .error (JsonError.describe raw)
  | .ok content => .ok ⟨path, raw, content⟩

end Vnpm.Package
