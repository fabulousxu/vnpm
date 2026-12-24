import Vnpm.Proofs.Validation

namespace Vnpm.Config.Dependencies

open DependencyRules

theorem production_truthy (cfg : Layers) (v : Value)
    (only : cfg.get "only" = some .null)
    (prod : cfg.get "production" = some v) (on : v.truthy) :
    Action.push .omitType (.text "dev") ∈ actions cfg := by
  simp [actions,groups,action,only,prod,matchesRule,Value.noPrimitive,Value.render,on]

theorem optional_strict (v : Value) :
    (matchesRule ⟨"optional",.no,.omitType⟩ v ↔ v = .flag false) ∧
    (matchesRule ⟨"optional",.yes,.includeType⟩ v ↔ v = .flag true) := by
  simp [matchesRule]

theorem additions_iff (side : Side) (xs : List Action) (v : Value) :
    v ∈ additions side xs ↔ Action.push side v ∈ xs := by
  simp only [additions, List.mem_filterMap]
  constructor
  · rintro ⟨item, mem, found⟩
    cases item with
    | fail => contradiction
    | push target value =>
      simp at found
      obtain ⟨rfl,rfl⟩ := found
      exact mem
  · exact fun mem => ⟨_, mem, by simp⟩

theorem resolve_omitted (cfg : Layers) (v : Value) :
    v ∈ (resolve cfg).omitTypes ↔
      (v ∈ inputs cfg "omit" ∨ .push .omitType v ∈ actions cfg) ∧
      v ∉ inputs cfg "include" ∧ .push .includeType v ∉ actions cfg := by
  rw [resolve,combine,omit_iff]
  simp [additions_iff]

theorem resolve_exclusive (cfg : Layers) {v : Value} (h : v ∈ (resolve cfg).includeTypes) :
    v ∉ (resolve cfg).omitTypes :=
  disjoint _ _ h

theorem input_scalar (cfg : Layers) (key : String) (v : Value)
    (found : fileScalar cfg key = some v) :
    inputs cfg key = [] ∧ ((nonArray cfg key).isSome ↔ v.truthy) := by
  cases truth : v.truthy <;> simp [inputs, nonArray, found, truth, guard]

theorem failure_action (cfg : Layers) (steps : List Action) (why : String)
    (h : steps.findSome? (actionError cfg) = some why) :
    failure cfg steps = some why := by
  simp [failure,h]

theorem failure_omit (cfg : Layers) (steps : List Action) (kind : String)
    (ok : steps.findSome? (actionError cfg) = none) (bad : nonArray cfg "omit" = some kind) :
    failure cfg steps = some (iterableError kind) := by
  simp [failure,ok,bad]

theorem failure_filter (cfg : Layers) (steps : List Action) (kind : String)
    (ok : steps.findSome? (actionError cfg) = none) (good : nonArray cfg "omit" = none)
    (bad : nonArray cfg "include" = some kind)
    (nonempty : inputs cfg "omit" ++ additions .omitType steps ≠ []) :
    failure cfg steps = some "include.includes is not a function" := by
  simp [failure,ok,good,bad,nonempty]

theorem error_preserved (cfg : Layers) (src : Source) (layer : Layer) (why : String)
    (h : cfg.dependencyError = some why) :
    (applySource cfg src layer).dependencyError = some why := by
  simp [applySource,h,Layers.set]

theorem first_error (cfg cur : Layers) (rest : List Source) (why : String)
    (h : cur.dependencyError = some why) :
    (rest.foldl (fun acc src => applySource acc src (cfg.atSource src)) cur).dependencyError =
      some why := by
  induction rest generalizing cur with
  | nil => exact h
  | cons src rest ih => exact ih _ (error_preserved _ _ _ _ h)

end Vnpm.Config.Dependencies
