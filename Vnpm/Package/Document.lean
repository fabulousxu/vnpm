import Vnpm.Data.JsonError

namespace Vnpm.Package

structure Document where
  path : String
  raw : String
  content : Json
  deriving Repr, BEq

def decode (path raw : String) : Except String Document :=
  match Json.parseFile raw with
  | .error _ => .error (JsonError.describe raw)
  | .ok content => .ok ⟨path, raw, content⟩

end Vnpm.Package
