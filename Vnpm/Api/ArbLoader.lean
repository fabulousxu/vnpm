import Vnpm.Api.Protocol
import Vnpm.Package.Transform

namespace Vnpm.Api.ArbLoader

structure Source where
  root : String
  path : String
  format : String
  digest : String
  deriving DecidableEq, Repr

def stale : Error := {code := "ESTALE", message := "Extension changed after discovery"}

def shape : Error :=
  {code := Package.Transform.shape.code, message := Package.Transform.shape.message}

def decodeSource : Json → Except Error Source
  | .arr [.str root,.str path,.str format,.str digest] => .ok ⟨root,path,format,digest⟩
  | _ => .error invalid

inductive Mode where
  | esm (query : String)
  | common
  deriving DecidableEq, Repr

def mode (saved observed : Source) (digest : String) : Except Error Mode :=
  if saved ≠ observed ∨ saved.digest ≠ digest then .error stale
  else if saved.format = "mjs" then .ok (.esm ("?h=" ++ saved.digest))
  else if saved.format = "cjs" then .ok .common
  else .error invalid

def encode : Mode → Json
  | .esm query => .arr [.str "module",.str query]
  | .common => .arr [.str "commonjs",.str ""]

/-- A nullish direct export allows falling back to default. A visible
    non-function is a shape error even if a default is present. -/
def pick (direct : Option Bool) (fallback : Bool) : Except Error Bool :=
  match direct with
  | some true => .ok true
  | none => if fallback then .ok false else .error shape
  | some false => .error shape

def plan : Json → Result
  | .arr [.str "load",saved,observed,.str digest] => do
    return encode (← mode (← decodeSource saved) (← decodeSource observed) digest)
  | .arr [.str "export",.bool direct,.bool fallback] => do
    return .bool (← pick direct fallback)
  | .arr [.str "export",.null,.bool fallback] => do
    return .bool (← pick none fallback)
  | _ => .error invalid

end Vnpm.Api.ArbLoader
