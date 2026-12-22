import Vnpm.Api.ConfigStore
import Vnpm.Config.Auth

namespace Vnpm.Api.ConfigAuth

open Config Config.Auth

def names := obsolete ++ fields

def schema := Json.arr (names.map fun k => .arr [.str k,
  ((paired k).map Json.str).getD .null,.bool (obsolete.contains k)])

def encode (p : Problem) : Json :=
  let layer := Json.str p.location.source.label
  match p.destination with
  | none => .obj [("action",.str "delete"),("key",.str p.key),("where",layer)]
  | some k => .obj [("action",.str "rename"),("from",.str p.key),("to",.str k),("where",layer)]

def inspectEntry (loc : Edit.Location) (scope : String) : String × Json → Except Error (Option Problem)
  | (k,.arr [.bool found,.bool partner]) => .ok (inspect loc scope k found partner)
  | _ => .error invalid

def inspectFile : Json → Except Error (List Problem)
  | .arr [.str layer,.str scope,.arr flags] => do
    let some loc := locations.find? (fun l => l.source.label == layer) | throw invalid
    if flags.length != names.length then throw invalid
    return (← (names.zip flags).mapM (inspectEntry loc scope)).filterMap id
  | _ => .error invalid

def check : Json → Result
  | .null => .ok schema
  | .arr files => do
    let problems := (← files.mapM inspectFile).flatten
    if problems.isEmpty then return .null
    return .arr [.str (invalidMessage problems),.arr (problems.map encode)]
  | _ => .error invalid

inductive Transfer where
  | remove | raw | current
  deriving Repr, BEq

def repair (taken original : Bool) : Transfer :=
  if taken then .remove else if original then .raw else .current

def moves : Json → Result
  | .null => .ok (.arr ([true,false].map fun taken => .arr ([true,false].map fun raw =>
    match repair taken raw with
    | .remove => .str "remove"
    | .raw => .str "raw"
    | .current => .str "current")))
  | _ => .error invalid

end Vnpm.Api.ConfigAuth
