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

theorem distinct_handlers : (rules.map Prod.fst).Nodup := by decide

/-- The host's lookup gets exactly the ordered list attached to this
    name, including absent names. It cannot pick another handler. -/
theorem effect_lookup (name : String) :
    effects.get? name = (rules.lookup name).map fun steps => Json.arr (steps.map Rule.encode) := by
  change (rules.map fun (key, steps) => (key, Json.arr (steps.map Rule.encode))).lookup name = _
  generalize rules = table
  induction table with
  | nil => rfl
  | cons row rest ih =>
    obtain ⟨key, steps⟩ := row
    cases eq : name == key <;> simp [List.lookup, ih, eq]

def mayWrite : Action → Bool
  | .set .input name _ => ["install-strategy", "save-prefix", "auth-type"].contains name
  | .set .flat name _ => ["installStrategy", "saveBundle", "savePrefix", "ignoreScripts",
      "ignoreExtension", "location", "global", "packageLock"].contains name
  | .delegate name => ["omit", "save-prefix"].contains name
  | .copy key => key.isNone || key == some "auth-type"

theorem targets_restricted (name : String) (steps : List Rule) (step : Rule) (a : Action)
    (entry : (name, steps) ∈ rules) (rule : step ∈ steps) (action : a ∈ step.yes ++ step.no) :
    mayWrite a = true := by
  have all : rules.all (fun row => row.2.all fun r => (r.yes ++ r.no).all mayWrite) = true := by decide
  exact List.all_eq_true.mp (List.all_eq_true.mp (List.all_eq_true.mp all _ entry) step rule) a action

def observed : Action → Bool
  | .set _ _ .observed => true
  | _ => false

/-- Only a short-circuited bundle can reuse a raw getter result.
    In particular no unconditional write reads an uninitialized value. -/
theorem observed_only_on_bundle (name : String) (steps : List Rule) (step : Rule)
    (entry : (name, steps) ∈ rules) (rule : step ∈ steps) :
    step.yes.any observed = false ∧ (step.no.any observed = true →
      name = "save-bundle" ∧ step.check = .truthy .input (some "save-bundle") ∧
      step.no = [.set .flat "saveBundle" .observed]) := by
  have all : rules.all (fun row => row.2.all fun r =>
    !r.yes.any observed && (!r.no.any observed || (row.1 == "save-bundle" &&
      r.check == .truthy .input (some "save-bundle") &&
      r.no == [.set .flat "saveBundle" .observed]))) = true := by decide
  have h := List.all_eq_true.mp (List.all_eq_true.mp all _ entry) step rule
  simp [and_assoc] at h
  grind

end Vnpm.Api.ConfigSelection
