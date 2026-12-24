import Vnpm.Api.ConfigNotice
import Vnpm.Config.Input

namespace Vnpm.Api.ConfigLoad

def entry (raw : String) (empty : Bool) : Option String :=
  if empty then none else Config.envKey? raw

def environment : Json → Result
  | .arr rows => do
    let keys ← rows.mapM fun r => do
      let .arr [.str key,.bool empty] := r | throw invalid
      return ((entry key empty).map Json.str).getD .null
    return .arr keys
  | _ => .error invalid

inductive Decision where
  | store | skip | refuse
  deriving Repr, BEq

def conflict (source : String) (defaultValue cli : Bool) : Decision :=
  if defaultValue then .store else if source == "env" && cli then .skip else .refuse

def exclusive : Json → Result
  | .arr [.str source,.str key,.str other,.bool isDefault,.bool cli] =>
    match conflict source isDefault cli with
    | .store => .ok (.bool true)
    | .skip => .ok (.bool false)
    | .refuse => .error { name := "TypeError", message := s!"--{key} cannot be provided when using --{other}" }
  | _ => .error invalid

def duplicate (layer source : String) (old used : Option String) : Result :=
  match old,used with
  | some earlier,_ =>
    .error {message := s!"double-loading \"{layer}\" configs from {source}, previously loaded from {earlier}"}
  | none,some other =>
    .error {message := s!"double-loading config \"{source}\" as \"{layer}\", previously loaded as \"{other}\""}
  | none,none => .ok .null

def optional : Json → Except Error (Option String)
  | .str s => .ok (some s)
  | .null => .ok none
  | _ => .error invalid

def register : Json → Result
  | .arr [.str layer,.str source,old,used] => do
    duplicate layer source (← optional old) (← optional used)
  | _ => .error invalid

def location (override windows dest : Bool) : String :=
  match Config.PrefixSource.choose override windows dest with
  | .env => "env"
  | .parent => "parent"
  | .dest => "dest"
  | .grandparent => "grandparent"

def global : Json → Result
  | .arr [.bool active,.bool override,.bool windows,.bool dest] =>
    if active then .error {message := "cannot load default global prefix more than once"}
    else .ok (.str (location override windows dest))
  | _ => .error invalid

end Vnpm.Api.ConfigLoad
