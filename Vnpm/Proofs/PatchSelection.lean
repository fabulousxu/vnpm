import Vnpm.Patch.Selection

namespace Vnpm.Patch.Selection

open Graph Resolver.Patches

theorem only_registry (t : Tree) (r out : Release) (ok : checked t r = .ok out) :
    out = r ∧ allRegistry t r = .ok true := by
  unfold checked at ok
  cases h : allRegistry t r with
  | error e => rw [h] at ok; contradiction
  | ok v =>
    rw [h] at ok
    cases v with
    | false => contradiction
    | true =>
      change Except.ok r = Except.ok out at ok
      exact ⟨(Except.ok.inj ok).symm,rfl⟩

theorem version_available (s : Selector) (versions : List String) (v : String)
    (ok : highest s versions = some v) : v ∈ versions ∧ accepts s v = true := by
  unfold highest at ok
  have mem := List.mem_of_mem_head? ok
  simpa using mem

theorem explicit_target (s : Selector) (versions : Option (List String)) (raw v : String)
    (nonempty : raw.isEmpty = false) (ok : onto s versions raw = .ok v) :
    SemVer.valid raw = some v := by
  simp only [onto,nonempty,Bool.not_false,↓reduceIte] at ok
  cases h : SemVer.valid raw with
  | none => rw [h] at ok; contradiction
  | some value =>
    rw [h] at ok
    change Except.ok value = Except.ok v at ok
    exact congrArg some (Except.ok.inj ok)

end Vnpm.Patch.Selection
