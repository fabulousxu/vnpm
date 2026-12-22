import Vnpm.Api.Protocol
import Vnpm.Graph.Inventory

namespace Vnpm.Api.ArbInventory

open Graph.Inventory

/-- Do not serialize a mutable, often cyclic graph. Emit the read order
    once, and let the host perform each getter only when it is reached. -/
inductive Read where
  | own | legacy | inherited | defined | fallback
  deriving Repr, DecidableEq

def source : LicenseSource → Json
  | .singular key => .arr [.str key, .bool false]
  | .plural key => .arr [.str key, .bool true]

def Read.toJson : Read → Json
  | .own => .arr [.str "own"]
  | .legacy => .arr [.str "legacy", .arr (spellings.map source)]
  | .inherited => .arr [.str "truthy"]
  | .defined => .arr [.str "defined"]
  | .fallback => .arr [.str "package"]

def addReads (field : Field) : List Read :=
  .own :: (if field = .license then [.legacy] else []) ++ [.inherited, .fallback]

/-- The public delete method does not apply the add-time projections. -/
def deleteReads : List Read := [.defined, .fallback]

def member : Field → Option String
  | .license => some "type"
  | .funding => some "url"
  | _ => none

def column (field : Field) : Json :=
  .arr [.str field.label, .arr ((addReads field).map Read.toJson),
    ((member field).map Json.str).getD .null]

inductive Action where
  | insert | replace | keep
  deriving Repr, DecidableEq

def action (occupied same : Bool) :=
  if occupied then (if same then Action.keep else .replace) else .insert

def Action.toJson : Action → Json
  | .insert => .str "insert"
  | .replace => .str "replace"
  | .keep => .str "keep"

def row (occupied : Bool) :=
  [false,true].map fun same => (action occupied same).toJson

def rules := Json.obj [
  ("primary",.str "location"), ("columns",.arr (fields.map column)),
  ("remove",.arr (deleteReads.map Read.toJson)),
  ("actions",.arr [.arr (row false),.arr (row true)]),
  ("foreign",.str "adding external node to inventory"),
  ("unsupported",.str "direct set() not supported, use inventory.add(node)")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbInventory
