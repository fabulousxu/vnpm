import Vnpm.Integrity.Recorded

namespace Vnpm.Install

inductive Action where
  | add | remove | change
  deriving Repr, DecidableEq

def Action.label : Action → String
  | .add => "ADD"
  | .remove => "REMOVE"
  | .change => "CHANGE"


structure Identity where
  version : String
  resolved : String
  integrity : String
  patch : Option String := none
  deriving Repr

def Identity.same (old new : Identity) :=
  if old.integrity.isEmpty && new.integrity.isEmpty then old.resolved == new.resolved
  else Integrity.equivalent (Integrity.parse old.integrity) (Integrity.parse new.integrity)

def action (actual ideal : Option Identity) (root bundled removed bins : Bool) : Option Action :=
  match actual, ideal with
  | _, none => some .remove
  | none, some _ => if bundled then none else some .add
  | some old, some new =>
    if root then none
    else if old.version != new.version || old.patch != new.patch || removed || !bins then some .change
    else if old.same new then none else some .change

end Vnpm.Install
