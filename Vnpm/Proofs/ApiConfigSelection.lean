import Vnpm.Api.ConfigSelection

namespace Vnpm.Api.ConfigSelection

open Package.Dependencies Config.DependencyRules

theorem tag_roundtrip (kind : SaveType) : SaveType.parse? (tag kind) = some kind := by
  cases kind <;> rfl

theorem tag_unique {a b : SaveType} (h : tag a = tag b) : a = b := by
  have same := congrArg SaveType.parse? h
  simpa [tag_roundtrip] using same

theorem tests_bounded (op : Toggle) (b : Bool) : (tests op b).length ≤ 2 := by
  cases op <;> cases b <;> decide

theorem tests_unique (op : Toggle) (b : Bool) : (tests op b).Nodup := by
  cases op <;> cases b <;> decide

/-- Looking up a stable value in the generated getter sequence and then
    taking the fallback if absent implements the toggle on every mode. -/
theorem decisions_correct (op : Toggle) (b : Bool) (kind : SaveType) :
    ((decisions op b).lookup kind).getD (change op b none) = change op b (some kind) := by
  cases op <;> cases b <;> cases kind <;> decide

theorem clear_iff (op : Toggle) (b : Bool) (old : Option SaveType) :
    change op b old = .clear ↔ b = false ∧ old = some (target op) := by
  cases old with
  | none => cases op <;> cases b <;> decide
  | some k => cases op <;> cases b <;> cases k <;> decide

theorem paired_iff (op : Toggle) (b : Bool) (old : Option SaveType) :
    change op b old = .write .peerOptional ↔
      b = true ∧ ((op = .peer ∧ old = some .optional) ∨ (op = .optional ∧ old = some .peer)) := by
  cases old with
  | none => cases op <;> cases b <;> decide
  | some k => cases op <;> cases b <;> cases k <;> decide

theorem unpair (op : Toggle) (other : SaveType) (paired : partner op = some other) :
    change op false (some .peerOptional) = .write other := by
  cases op <;> simp [partner] at paired <;> subst other <;> rfl

def after (mode : Option SaveType) : Edit → Option SaveType
  | .write v => some v
  | .clear => none
  | .keep => mode

theorem idempotent (op : Toggle) (b : Bool) (mode : Option SaveType) :
    let new := after mode (change op b mode)
    after new (change op b new) = new := by
  cases mode with
  | none => cases op <;> cases b <;> decide
  | some k => cases op <;> cases b <;> cases k <;> decide

theorem trigger_covered (name : String) :
    name ∈ triggers ↔ name = "include" ∨ name ∈ (groups.flatMap Prod.snd).map Condition.key := by
  simp [triggers,groups]
  grind

end Vnpm.Api.ConfigSelection
