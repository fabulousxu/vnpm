import Vnpm.Api.ConfigStore

namespace Vnpm.Api.ConfigSave

inductive Kind where
  | missing | regular | refused
  deriving Repr, DecidableEq

inductive Action where
  | skip | create | write | delete
  deriving Repr, DecidableEq

inductive Failure where
  | invalidFile | stale
  deriving Repr, DecidableEq

def decideSave (initial current : Kind) (same empty : Bool) : Except Failure Action :=
  match initial,current with
  | .refused,_ | _,.refused => .error .invalidFile
  | .missing,.missing => .ok (if empty then .skip else .create)
  | .regular,.regular => if same then .ok (if empty then .delete else .write) else .error .stale
  | _,_ => .error .stale

def parse : Json → Except Error Kind
  | .null => .ok .missing
  | .bool true => .ok .regular
  | .bool false => .ok .refused
  | _ => .error invalid

def encode : Action → Json
  | .skip => .str "skip"
  | .create => .str "create"
  | .write => .str "write"
  | .delete => .str "delete"

def failure : Failure → Error
  | .invalidFile => {code := "EUNSAFEFILE",message := "Expected a file-backed configuration with a single regular file"}
  | .stale => {code := "ESTALE",message := "Config changed since it was loaded"}

def plan : Json → Result
  | .arr [initial,current,.bool same,.bool empty] => do
    let action ← (decideSave (← parse initial) (← parse current) same empty).mapError failure
    return encode action
  | _ => .error invalid

end Vnpm.Api.ConfigSave
