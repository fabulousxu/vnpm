import Vnpm.Config.Display
import Vnpm.Proofs.Json
import Vnpm.Proofs.Collate

namespace Vnpm.Config.Layers

/-- The complete multi-key read is rejected before any requested values are printed. -/
theorem getLines_public {cfg : Layers} {keys lines : List String}
    (h : cfg.getLines keys = .ok lines) (key : String) (mem : key ∈ keys) :
    cfg.privateField key = false := by
  unfold getLines at h
  split at h
  · contradiction
  · rename_i missing
    have rejected := List.find?_eq_none.mp missing key mem
    simp [readFailure] at rejected
    exact rejected.1.1

theorem publicJson_excludes {cfg : Layers} {key : String} {value : Json}
    (h : (key, value) ∈ cfg.publicJson.fields) :
    protectedKey key = false ∧ cfg.privateField key = false := by
  obtain ⟨k, hk, result⟩ := List.mem_filterMap.mp (Json.object_member h)
  have safe : cfg.privateField k = false := by
    simpa using (Bool.and_eq_true_iff.mp (List.mem_filter.mp hk).2).1
  have keyEq : k = key := by
    cases h' : cfg.find k <;> simp [h'] at result
    exact result.1
  subst key
  exact ⟨(Bool.or_eq_false_iff.mp safe).1, safe⟩

end Vnpm.Config.Layers

namespace Vnpm.Config

theorem sortKeys_perm (keys : List String) : (sortKeys keys).Perm keys := by
  exact Collate.sortBy_perm keys id

theorem sortKeys_ordered (keys : List String) :
    (sortKeys keys).Pairwise (fun a b => Collate.le (Collate.key a) (Collate.key b) = true) :=
  Collate.sortBy_ordered keys id

theorem sortKeys_member (keys : List String) (k : String) : k ∈ sortKeys keys ↔ k ∈ keys :=
  (sortKeys_perm keys).mem_iff

theorem Layers.publicJson_unique (cfg : Layers) : (cfg.publicJson.fields.map Prod.fst).Nodup :=
  Json.object_unique _

theorem Layers.publicJson_indexed (cfg : Layers) :
    ∃ nums : List (Nat × String), ∃ names : List String,
      cfg.publicJson.fields.map Prod.fst = nums.map Prod.snd ++ names ∧
      (∀ p ∈ nums, Json.index? p.2 = some p.1) ∧
      nums.Pairwise (fun a b => a.1 ≤ b.1) ∧
      (∀ k ∈ names, Json.index? k = none) := by
  unfold publicJson
  generalize List.filterMap _ _ = entries
  obtain ⟨nums,seq,numeric,increasing⟩ := Json.object_order entries
  refine ⟨nums,_,seq,numeric,increasing,?_⟩
  intro k h
  simpa [Json.numeric] using (List.mem_filter.mp h).2

end Vnpm.Config
