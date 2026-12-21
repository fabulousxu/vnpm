import Vnpm.Api.Request

namespace Vnpm.Api.Stream

open Request

/-- The parser reports a completed value and a stack of ancestor keys.
    Every supported path either uses the first key or ignores it. -/
inductive Action where
  | skip | metadata | flush | pair | item | package | detailed
  deriving Repr, DecidableEq

def Action.text : Action → String
  | .skip => "skip"
  | .metadata => "metadata"
  | .flush => "flush"
  | .pair => "pair"
  | .item => "item"
  | .package => "package"
  | .detailed => "detailed"

def Action.delivers : Action → Bool
  | .skip | .metadata | .flush => false
  | _ => true

def action (reply : Reply) (matchesFirst : Bool) (depth : Nat) : Action :=
  match reply with
  | .pairs => if depth == 1 then .pair else .skip
  | .items => if depth == 1 then .item else .skip
  | .search detailed =>
    if depth == 0 then .skip
    else if !matchesFirst then .metadata
    else if depth < 2 then .skip
    else if depth > 2 then .flush
    else if detailed then .detailed else .package
  | .json | .ignore => .skip

/-- The last column covers depths 3 and greater. Compile once per stream
    so response chunks and potentially large values stay in Node. -/
def row (reply : Reply) (matchesFirst : Bool) :=
  (List.range 4).map fun depth => (action reply matchesFirst depth).text

def table (reply : Reply) :=
  let key := match reply with
    | .search _ => Json.str "objects"
    | _ => Json.null
  Json.arr [key,.arr ((row reply false).map Json.str),.arr ((row reply true).map Json.str)]

def streaming : String → Option Reply
  | "pairs" => some .pairs
  | "items" => some .items
  | "package" => some (.search false)
  | "detailed" => some (.search true)
  | _ => none

def plan : Json → Result
  | .str name => match streaming name with
    | none => .error invalid
    | some reply => .ok (table reply)
  | _ => .error invalid

end Vnpm.Api.Stream
