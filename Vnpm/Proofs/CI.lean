import Vnpm.Config.CI

namespace Vnpm.Config.CI

theorem opted_out (env : Environment) (off : env.lookup "CI" = some "false") :
    vendor env = none ∧ agent env = "" ∧ github env = false ∧ gitlab env = false ∧ circle env = false := by
  have e : enabled env = false := by simp [enabled,off]
  have v : vendor env = none := by simp [vendor,e]
  simp [agent,v,github,gitlab,circle,e]

theorem matched {env : Environment} {name : String} (ok : vendor env = some name) :
    enabled env = true ∧ ∃ rule, (name,rule) ∈ vendors ∧ matchesEnv env rule = true := by
  unfold vendor at ok
  split at ok
  · rename_i active
    cases h : vendors.reverse.find? (fun v => matchesEnv env v.2) with
    | none => simp [h] at ok
    | some v =>
      obtain ⟨key,rule⟩ := v
      rw [h] at ok
      cases ok
      exact ⟨active,rule,List.mem_reverse.mp (List.mem_of_find?_eq_some h),
        List.find?_some (p := fun v : String × Predicate => matchesEnv env v.2) h⟩
  · contradiction

theorem priority (env : Environment) (name : String) (rule : Predicate)
    (before after : List (String × Predicate)) (on : enabled env = true)
    (parts : vendors = before ++ (name,rule) :: after)
    (hit : matchesEnv env rule = true)
    (last : ∀ v ∈ after, matchesEnv env v.2 ≠ true) :
    vendor env = some name := by
  have ignored : after.reverse.find? (fun v => matchesEnv env v.2) = none :=
    List.find?_eq_none.mpr fun v h => last v (List.mem_reverse.mp h)
  simp [vendor,on,parts,List.reverse_append,List.find?_append,ignored,hit]

theorem unidentified (env : Environment) (unknown : ∀ v ∈ vendors, matchesEnv env v.2 ≠ true) :
    agent env = "" := by
  have nop : vendors.reverse.find? (fun v => matchesEnv env v.2) = none :=
    List.find?_eq_none.mpr fun v h => unknown v (List.mem_reverse.mp h)
  have v : vendor env = none := by simp [vendor,nop]
  simp [agent,v]

end Vnpm.Config.CI
