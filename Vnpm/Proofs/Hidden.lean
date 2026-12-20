import Vnpm.Lockfile.Hidden

namespace Vnpm.Lockfile.Hidden

theorem missing_iff (facts : List Fact) (names : List String) :
    missing facts names = none ↔ ∀ name ∈ names, ∃ f ∈ facts, f.location? = some name := by
  simp [missing, List.find?_eq_none, Std.HashSet.contains_ofList]

theorem validate_iff (lockTime : Int) (packages : Json) (facts : List Fact) :
    validate lockTime packages facts = none ↔
      (∀ f ∈ facts, f.problem lockTime (listed packages) = none) ∧
      ∀ loc ∈ packages.fields.map Prod.fst, ∃ f ∈ facts, f.location? = some loc := by
  rw [← missing_iff, ← List.findSome?_eq_none_iff]
  unfold validate
  cases h : facts.findSome? (Fact.problem lockTime (listed packages)) <;> simp [h]

theorem usable_iff (input : Input) (lockTime : Int) (facts : List Fact) :
    (check input lockTime facts).loaded ↔ input.loaded ∧
      validate lockTime (input.data.get "packages") facts = none := by
  unfold check
  split <;> simp_all [reject]

theorem directory_fresh {input : Input} {lockTime modified : Int} {loc : String} {facts : List Fact}
    (usable : (check input lockTime facts).loaded) (observed : Fact.directory loc modified ∈ facts) :
    modified ≤ lockTime + tolerance ∧
      (container loc ∨ (listed (input.data.get "packages")).contains loc) := by
  have valid := ((usable_iff input lockTime facts).mp usable).2
  have noProblem := ((validate_iff ..).mp valid).1 _ observed
  rw [Fact.problem] at noProblem
  split at noProblem
  · contradiction
  · split at noProblem
    · contradiction
    · simp_all
      grind

end Vnpm.Lockfile.Hidden
