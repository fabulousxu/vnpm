import Vnpm.Install.Transaction

namespace Vnpm.Install.Transaction

/-- A replacement owns its destination plus the temporary slots it uses.
    An absent backup means the destination was empty. An absent source
    requests removal. A directory may represent an entire subtree. -/
structure Replacement where
  dest : String
  backup : Option String
  source : Option String
  deriving Repr, BEq

namespace Replacement

def paths (r : Replacement) :=
  r.dest :: (r.backup.toList ++ r.source.toList)

def actions (r : Replacement) :=
  r.backup.toList.map (Action.move r.dest) ++ r.source.toList.map (Action.move · r.dest)

def Ready (r : Replacement) (s : Store α) : Prop :=
  (match r.backup with
   | none => s r.dest = .empty
   | some b => s r.dest ≠ .empty ∧ s b = .empty) ∧
  (∀ p, r.source = some p → s p ≠ .empty)

def desired (r : Replacement) (s : Store α) : Slot α :=
  (r.source.map s).getD .empty

def Installed (r : Replacement) (s t : Store α) : Prop :=
  t r.dest = r.desired s ∧
  (∀ b, r.backup = some b → t b = s r.dest) ∧
  (∀ p, r.source = some p → t p = .empty)

end Replacement

/-- The transaction allocates a private backup only if the destination
    exists after parent creation and retention. -/
structure Pending where
  dest : String
  source : Option String

def Pending.reserve (p : Pending) (backup : Option String) : Replacement :=
  ⟨p.dest,backup,p.source⟩

end Vnpm.Install.Transaction
