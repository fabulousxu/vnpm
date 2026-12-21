import Vnpm.Api.Protocol

namespace Vnpm.Api.Funding

/-- The JS caller keeps object references. It sends only slot types and
    WHATWG parser observations, never the contents of the funding object. -/
inductive Shape where
  | hole
  | shorthand
  | nested
  | other
  deriving Repr, DecidableEq

structure Slot where
  shape : Shape
  protocol : String := ""
  hasHost : Bool := false
  deriving Repr

structure Input where
  many : Bool
  truthy : Bool
  slots : List Slot
  deriving Repr

def slot : Json → Except Error Slot
  | .null => .ok ⟨.hole,"",false⟩
  | .arr [.str tag,.str scheme,.bool host] => do
    let shape ← match tag with
      | "string" => pure Shape.shorthand
      | "array" => pure .nested
      | "other" => pure .other
      | _ => throw invalid
    return ⟨shape,scheme,host⟩
  | _ => .error invalid

def input : Json → Except Error Input
  | .arr [.bool many,.bool truthy,.arr xs] => do
    return ⟨many,truthy,← xs.mapM slot⟩
  | _ => .error invalid

/-- The response selects original JS slots by position. A hole in a
    sparse array differs from a slot containing undefined. -/
def action (s : Slot) : Json :=
  match s.shape with
  | .shorthand => .str "wrap"
  | .hole => .str "hole"
  | _ => .str "reuse"

def normalize (i : Input) : Json :=
  if i.many then .arr (i.slots.map action)
  else if i.truthy then i.slots.head?.map action |>.getD .null
  else .null

def permitted (s : Slot) : Bool :=
  (s.protocol == "http:" || s.protocol == "https:") && s.hasHost

def item (s : Slot) : Bool :=
  match s.shape with
  | .hole => true
  | .nested => false
  | _ => permitted s

def valid (i : Input) : Bool :=
  i.truthy && if i.many then i.slots.all item else i.slots.head?.any permitted

def validate (data : Json) : Result := do
  return .bool (valid (← input data))

def plan (data : Json) : Result := normalize <$> input data

end Vnpm.Api.Funding
