import Vnpm.Api.ConfigLoad

namespace Vnpm.Api.ConfigLoad

theorem env_entry (s k : String) (empty : Bool) :
    entry s empty = some k ↔ empty = false ∧ Config.envKey? s = some k := by
  cases empty <;> simp [entry]

theorem skip_iff (src : String) (unset cli : Bool) :
    conflict src unset cli = .skip ↔ unset = false ∧ src = "env" ∧ cli = true := by
  simp [conflict]
  split <;> simp_all

theorem store_iff (src : String) (unset cli : Bool) :
    conflict src unset cli = .store ↔ unset = true := by
  cases unset <;> simp [conflict]
  split <;> simp

theorem conflict_error (src k other : String) (cli : Bool) (h : src ≠ "env" ∨ cli = false) :
    exclusive (.arr [.str src,.str k,.str other,.bool false,.bool cli]) =
      .error { name := "TypeError", message := s!"--{k} cannot be provided when using --{other}" } := by
  rcases h with h | h <;> simp [exclusive,conflict,h]

theorem duplicate_iff (layer source : String) (old used : Option String) :
    (duplicate layer source old used).isOk = true ↔ old = none ∧ used = none := by
  cases old <;> cases used <;> simp [duplicate,Except.isOk] <;> rfl

theorem prior_first (layer source old : String) (used : Option String) :
    duplicate layer source (some old) used = duplicate layer source (some old) none := by
  cases used <;> rfl

theorem supplied_wins (windows dest : Bool) : location true windows dest = "env" := by rfl

theorem staged_iff (override windows dest : Bool) :
    location override windows dest = "dest" ↔ override = false ∧ windows = false ∧ dest = true := by
  cases override <;> cases windows <;> cases dest <;> decide

theorem second_load_rejected (override windows dest : Bool) :
    (global (.arr [.bool true,.bool override,.bool windows,.bool dest])).isOk = false := by rfl

end Vnpm.Api.ConfigLoad
