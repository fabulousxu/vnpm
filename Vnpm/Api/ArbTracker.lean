import Vnpm.Api.Protocol

namespace Vnpm.Api.ArbTracker

inductive Step where
  | begin | child | skip | finish | advance
  | existsAlready | missing | noParent | empty
  deriving Repr, BEq, DecidableEq

/-- A subsection lookup has its own key independent of its display name.
    Finishing a subsection with no parent still attempts the host access. -/
def choose (add parent sub cached named : Bool) : Step :=
  if add then
    if sub then
      if !parent then .noParent else if cached then .skip else .child
    else if parent then .existsAlready else if named then .begin else .empty
  else if sub then
    if !parent || cached then .advance else .skip
  else if parent then .finish else .missing

def Step.tag : Step → String
  | .begin => "begin"
  | .child => "child"
  | .skip => "skip"
  | .finish => "finish"
  | .advance => "advance"
  | .existsAlready => "duplicate"
  | .missing => "missing"
  | .noParent => "parent"
  | .empty => "empty"

structure Count where
  value : Nat
  total : Nat
  deriving Repr, BEq

def initial : Count := ⟨0,100⟩
def Count.done (c : Count) := decide (c.total ≤ c.value)
def Count.extend (c : Count) : Count := { c with total := c.total + 1 }
def Count.advance (c : Count) : Count := { c with value := c.value + 1 }
def Count.finish (c : Count) : Count := { c with value := c.total }
def Count.json (c : Count) := Json.arr [.num c.value,.num c.total,.bool c.done]

def failure (name : String) : String → Result
  | "duplicate" => .error {message := s!"Tracker \"{name}\" already exists"}
  | "missing" => .error {message := s!"Tracker \"{name}\" does not exist"}
  | "parent" => .error {message := s!"Parent tracker \"{name}\" does not exist"}
  | "empty" => .error {message := "proggy: Tracker needs a name"}
  | _ => .error invalid

def change (c : Count) : String → Result
  | "extend" => .ok c.extend.json
  | "advance" => .ok c.advance.json
  | "finish" => .ok c.finish.json
  | _ => .error invalid

def plan : Json → Result
  | .null => .ok initial.json
  | .arr [.str "absent"] => .error {message := "Tracker can't be null or undefined"}
  | .arr [.str "step",.bool a,.bool p,.bool s,.bool c,.bool n] =>
    .ok (.str (choose a p s c n).tag)
  | .arr [.str "error",.str name,.str reason] => failure name reason
  | .arr [.str op,.num ⟨.ofNat v,0⟩,.num ⟨.ofNat t,0⟩] =>
    if v ≤ t ∧ t < 9007199254740991 then change ⟨v,t⟩ op else .error invalid
  | _ => .error invalid

end Vnpm.Api.ArbTracker
