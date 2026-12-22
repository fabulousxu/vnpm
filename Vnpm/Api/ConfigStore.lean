import Vnpm.Api.Protocol
import Vnpm.Config.Edit

namespace Vnpm.Api.ConfigStore

open Config

def levels : List Source := priority.reverse

def file : Source → Option Edit.Location
  | .user => some .user
  | .project => some .project
  | .global => some .global
  | _ => none

def validate (s : Source) : Bool := (file s).isSome || s == .env

def mode (s : Source) : Json :=
  match file s with
  | none => .null
  | some .user => .num 384
  | some _ => .num 438

def row (s : Source) : Json :=
  .arr [.str s.label,mode s,.bool (validate s)]

/-- Bit i means that the i-th object in low-to-high prototype order
    *owns* the key, irrespective of its value (even undefined). -/
def owner (mask : Nat) : Option Source :=
  priority.find? fun s => mask.testBit (levels.idxOf s)

def owners : List Json :=
  (List.range (2^levels.length)).map fun mask => ((owner mask).map (Json.str ∘ Source.label)).getD .null

/-- The order in which the config loader runs differs from the order
    in which values shadow one another. -/
def loadOrder : List Source := [.defaults,.builtin,.cli,.env,.project,.user,.global]

def plan : Json → Result
  | .null => .ok (.obj [
      ("levels",.arr (levels.map row)),("owners",.arr owners),
      ("load",.arr (loadOrder.map (Json.str ∘ Source.label))),
      ("before",.obj [("read",.str "call config.load() before reading values"),
        ("set",.str "call config.load() before setting values"),
        ("delete",.str "call config.load() before deleting values"),
        ("save",.str "call config.load() before saving")]),
      ("location",.str "invalid config location param: "),
      ("immutable",.str "cannot change internal config data structure")])
  | _ => .error invalid

end Vnpm.Api.ConfigStore
