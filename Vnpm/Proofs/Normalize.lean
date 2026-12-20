import Vnpm.Package.Normalize
import Vnpm.Proofs.Object

namespace Vnpm.Package.Normalize

theorem dropOptional_exact (prod optional : Json.Fields) (p : String × Json) :
    p ∈ dropOptional prod optional ↔ p ∈ prod ∧ optional.lookup p.1 = none := by
  simp [dropOptional]

theorem dropOptional_idempotent (prod optional : Json.Fields) :
    dropOptional (dropOptional prod optional) optional = dropOptional prod optional := by
  simp [dropOptional, List.filter_filter]

theorem private_removed (d : Json) (key : String)
    (privateKey : key.startsWith "_") (other : key ≠ "_id") :
    (attributes d).get? key = none := by
  unfold attributes
  simp only [Bool.false_eq_true, ↓reduceIte]
  split
  · rw [Json.get_set_other other]
    apply List.lookup_eq_none_iff.mpr
    intro p hp
    have no := (List.mem_filter.mp hp).2
    exact bne_iff_ne.mpr (fun h => by simp [← h, privateKey] at no)
  · apply List.lookup_eq_none_iff.mpr
    intro p hp
    have no := (List.mem_filter.mp hp).2
    exact bne_iff_ne.mpr (fun h => by simp [← h, privateKey] at no)

theorem scripts_keep_strings (d : Json) (fields : Json.Fields)
    (input : d.get "scripts" = .obj fields) (p : String × Json) :
    p ∈ ((scripts d).get "scripts").fields ↔ p ∈ fields ∧ p.2.string?.isSome := by
  rw [scripts, input]
  simp [Json.get, Json.get_set, Json.fields]

end Vnpm.Package.Normalize
