import Vnpm.Api.Protocol

namespace Vnpm.Api.ArbDecision

/-- A branch is a single observable property or method call on live JS
    objects. The host visits only the chosen path and retains every object. -/
inductive Tree (α β : Type) where
  | leaf (value : β)
  | ask (query : α) (yes no : Tree α β)
  deriving Repr

variable {α β : Type}

def Tree.run (read : α → Bool) : Tree α β → β
  | .leaf v => v
  | .ask k yes no => if read k then yes.run read else no.run read

def Tree.trace (read : α → Bool) : Tree α β → List α
  | .leaf _ => []
  | .ask k yes no => k :: (if read k then yes.trace read else no.trace read)

def Tree.encode (key : α → String) (value : β → Json) : Tree α β → Json
  | .leaf v => value v
  | .ask k yes no => .arr [.str (key k),yes.encode key value,no.encode key value]

/-- Interpreter for the wire format. A scalar is final, so even a
    false or null leaf cannot trigger observation of another field. -/
def follow (read : String → Bool) : Json → Json
  | .arr [.str k,yes,no] => if read k then follow read yes else follow read no
  | v => v

/-- Left-to-right conjunction with arbitrary continuations. A false
    observation skips the remaining keys, including effectful getters. -/
def requireAll (keys : List α) (yes no : Tree α β) : Tree α β :=
  keys.foldr (fun k next => .ask k next no) yes

/-- A list of alternatives in priority order. Each alternative requires
    all its observations to hold. No speculative reads are allowed. -/
def alternatives (groups : List (List α)) (yes no : Tree α β) : Tree α β :=
  groups.foldr (fun keys next => requireAll keys yes next) no

def anyOf (groups : List (List α)) : Tree α Bool :=
  alternatives groups (.leaf true) (.leaf false)

end Vnpm.Api.ArbDecision
