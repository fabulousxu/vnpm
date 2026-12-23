import Vnpm.Lockfile.Yarn
import Vnpm.Integrity.Recorded
import Vnpm.Proofs.Integrity

namespace Vnpm.Lockfile.Yarn

theorem npm_precedence (ctx : Package.Spec.Context) (t : Table) (s : Package.Spec.Result) :
    check ctx t true s = .ok none := by
  simp [check, pure, Except.pure]

theorem no_match (ctx : Package.Spec.Context) (t : Table) (s : Package.Spec.Result)
    (miss : t.lookup s.request.raw = none) : check ctx t false s = .ok none := by
  simp [check, miss, pure, Except.pure]

theorem no_address (ctx : Package.Spec.Context) (t : Table) (s : Package.Spec.Result)
    (entry : Json) (hit : t.lookup s.request.raw = some entry) (absent : entry.text "resolved" = "") :
    check ctx t false s = .ok none := by
  simp [check, hit, absent, pure, Except.pure]

theorem non_registry (s : Package.Spec.Result) (version url : String) (externalSpec : s.registry = false) :
    effective s version url = url := by
  simp [effective, registrySource, externalSpec]

end Vnpm.Lockfile.Yarn

namespace Vnpm.Integrity

theorem equivalent_common (old new : List Hash) (eq : equivalent old new = true) :
    ∃ a ∈ old, ∃ b ∈ new, a.alg = b.alg ∧ a.digest = b.digest ∧
      strongest (new.filter fun h => old.any (·.alg == h.alg)) = some a.alg := by
  obtain ⟨a, ma, ok⟩ := List.any_eq_true.mp eq
  obtain ⟨best, b, mb, alg, digest⟩ := (match_iff _ a).mp ok
  exact ⟨a, ma, b, (List.mem_filter.mp mb).1, alg.symm, digest.symm, best⟩

theorem new_algorithms_only (old new : List Hash) (h : Hash)
    (added : h ∈ distinctAlgorithms old new) :
    h ∈ new ∧ ∀ prior ∈ old, prior.alg ≠ h.alg := by
  simp [distinctAlgorithms] at added
  refine ⟨added.1, ?_⟩
  intro prior inOld eq
  have hit := added.2 prior inOld
  rw [eq] at hit
  cases h.alg <;> contradiction

theorem combine_preserves (old new result : List Hash)
    (ok : combine old new = .ok result) (h : Hash)
    (alg : ∃ prior ∈ old, prior.alg = h.alg) : h ∈ result ↔ h ∈ old := by
  unfold combine at ok
  split at ok
  · cases ok
  cases ok
  rw [List.mem_append]
  refine or_iff_left ?_
  intro added
  obtain ⟨prior, mem, eq⟩ := alg
  exact (new_algorithms_only _ _ h added).2 prior mem eq

end Vnpm.Integrity
