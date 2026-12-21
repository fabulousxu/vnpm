import Vnpm.Proofs.ArboristSwitches
import Vnpm.Proofs.Object

namespace Vnpm.Arborist.Plan

theorem only_true (v : Json) : grant v = true ↔ v = .bool true := by
  cases v <;> simp [grant]

theorem all_true (v : Json) : repeated v = true ↔
    ∃ xs, v = .arr xs ∧ xs ≠ [] ∧ ∀ x ∈ xs, x = .bool true := by
  cases v <;> simp [repeated, List.all_eq_true, only_true]

theorem untouched_option (o : Options) (key : String) (other : key ≠ "dangerouslyAllowAllScripts") :
    (executionOptions o).arb.get? key = o.arb.get? key := by
  simp only [executionOptions]
  split <;> simp [Json.get_set_other other]

theorem raw_authorization (ctx : Config.Context) (o : Options) :
    (loaded ctx (executionOptions o)).config.flag "dangerously-allow-all-scripts" = true ↔
      o.arb.get "dangerouslyAllowAllScripts" = .bool true ∨
      ∃ xs, o.arb.get "dangerouslyAllowAllScripts" = .arr xs ∧
        xs ≠ [] ∧ ∀ x ∈ xs, x = .bool true := by
  rw [explicit_bypass, ← all_true]
  simp only [executionOptions]
  split
  · next h =>
    refine iff_of_true ?_ (Or.inr h)
    simp [Json.get, Json.get_set]
  · next h => simp [h]

theorem veto (ctx : Config.Context) (o : Options) (xs : List Json)
    (array : o.arb.get "dangerouslyAllowAllScripts" = .arr xs)
    (conflict : ∃ x ∈ xs, x ≠ .bool true) :
    (loaded ctx (executionOptions o)).config.flag "dangerously-allow-all-scripts" = false := by
  obtain ⟨x,mem,denied⟩ := conflict
  rw [← Bool.not_eq_true, raw_authorization, array]
  rintro (h | ⟨ys, eq, _, all⟩)
  · contradiction
  · cases eq
    exact denied (all x mem)

theorem ignore_repeats (ctx : Config.Context) (o : Options) :
    (loaded ctx (executionOptions o)).config.flag "ignore-scripts" = o.flag "ignoreScripts" := by
  rw [skip_scripts]
  simp only [Options.flag, Json.get, untouched_option o "ignoreScripts" (by decide)]

end Vnpm.Arborist.Plan
