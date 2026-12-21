import Vnpm.Api.PackClaims
import Vnpm.Proofs.ApiMembership
import Vnpm.Proofs.Integrity

namespace Vnpm.Api.PackClaims

open Integrity

theorem unrecognized_blocked : admitted .unrecognized true = .error refused := rfl

theorem no_assurance (state : Bool) (xs : List Hash)
    (ok : admitted .unrecognized state = .ok xs) :
    state = false ∧ xs = [] := by
  cases state <;> simp_all [admitted]

theorem overlap_iff (xs ys : List Hash) (alg : Algorithm) :
    overlap xs ys alg = true ↔
    ∃ x ∈ xs, x.alg = alg ∧ ∃ y ∈ ys, y.alg = alg ∧ y.digest = x.digest := by
  simp [overlap]

theorem shared_iff (xs ys : List Hash) (x : Hash) :
    x ∈ shared xs ys ↔ x ∈ xs ∧ ∃ y ∈ ys, y.alg = x.alg := by
  simp [shared]

theorem merged (xs ys : List Hash) (p : Plan) (ok : merge xs ys = .ok p) :
    p.caller = xs ∧ p.registry = ys ∧ ∀ x ∈ shared xs ys, overlap xs ys x.alg = true := by
  simp only [merge] at ok
  split at ok
  · split at ok
    · split at ok
      · contradiction
      · split at ok
        · cases ok
          exact ⟨rfl,rfl,List.all_eq_true.mp (by assumption)⟩
        · contradiction
    · contradiction
  · rename_i absent
    cases ok
    have empty : shared xs ys = [] := by
      cases e : shared xs ys <;> simp [e] at absent ⊢
    simp [empty]

theorem computed (p : Plan) (alg : Algorithm) :
    alg ∈ p.measurements ↔
    alg = .sha512 ∨ strongest p.caller = some alg ∨ strongest p.registry = some alg := by
  simp [Plan.measurements]

def Supported (claims measured : List Hash) :=
  claims = [] ∨ ∃ h ∈ measured, strongest claims = some h.alg ∧
    ∃ x ∈ claims, x.alg = h.alg ∧ x.digest = h.digest

theorem checked_input (claims measured : List Hash) (body : ByteArray)
    (ok : check claims body measured = .ok ()) : Supported claims measured := by
  unfold check at ok
  split at ok
  · left
    exact List.isEmpty_iff.mp (by assumption)
  · right
    split at ok
    · split at ok
      · rename_i h found
        cases accepted : accept claims body h with
        | error err => rw [accepted] at ok; contradiction
        | ok verified =>
          exact ⟨h,List.mem_of_find?_eq_some found,(accept_iff ..).mp ⟨verified,accepted⟩⟩
      · contradiction
    · contradiction

theorem released (p : Plan) (body : ByteArray) (measured : List Hash) (out : Wire.Packet)
    (ok : release p body measured = .ok out) :
    Supported p.caller measured ∧ Supported p.registry measured ∧
      out.body = body ∧ ∃ pin ∈ measured, pin.alg = .sha512 ∧ out.metadata = .str pin.render := by
  simp only [release,bound_success] at ok
  obtain ⟨_,first,_,second,sent⟩ := ok
  split at sent
  · rename_i h found
    have alg := List.find?_some found
    cases sent
    exact ⟨checked_input _ _ _ first,checked_input _ _ _ second,rfl,
      h,List.mem_of_find?_eq_some found,by simpa using alg,rfl⟩
  · contradiction

theorem no_mismatch (p : Plan) (body : ByteArray) (measured : List Hash)
    (bad : ¬ Supported p.caller measured ∨ ¬ Supported p.registry measured) :
    ∀ out, release p body measured ≠ .ok out := by
  intro out ok
  obtain ⟨first,second,_⟩ := released _ _ _ _ ok
  exact bad.elim (· first) (· second)

end Vnpm.Api.PackClaims
