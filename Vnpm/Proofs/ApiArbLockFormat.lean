import Vnpm.Api.ArbLockFormat
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbLockFormat
open ArbDecision

theorem entry_index (row : Json × Nat) (e : Entry) (valid : entry row = .ok e) :
    e.index = row.2 := by
  unfold entry at valid
  split at valid
  · split at valid
    · simp [pure,Except.pure] at valid
      subst e
      rfl
    · contradiction
  · contradiction

theorem parsed_indices (rows : List (Json × Nat)) (keys : List Entry)
    (ok : rows.mapM entry = .ok keys) : keys.map Entry.index = rows.map Prod.snd := by
  induction rows generalizing keys with
  | nil =>
    simp [pure,Except.pure] at ok
    simp [← ok]
  | cons row rest ih =>
    rw [List.mapM_cons] at ok
    cases h : entry row with
    | error => simp [h,Bind.bind,Except.bind] at ok
    | ok first =>
      cases t : rest.mapM entry with
      | error => simp [h,t,Bind.bind,Except.bind] at ok
      | ok tail =>
        simp [h,t,Bind.bind,Except.bind,pure,Except.pure] at ok
        subst keys
        simp [entry_index _ _ h,ih _ t]

theorem ordered (keys : List Entry) :
    (sorted keys).Pairwise (fun x y => before x y = true) := by
  apply List.pairwise_mergeSort
  · simp only [before,decide_eq_true_eq]
    exact fun _ _ _ => List.le_trans
  · simp only [before,Bool.or_eq_true,decide_eq_true_eq]
    exact fun _ _ => List.le_total _ _

theorem permutation (rows : List Json) (keys : List Entry)
    (ok : rows.zipIdx.mapM entry = .ok keys) :
    (indices keys).Perm (List.range' 0 rows.length) := by
  have p := (List.mergeSort_perm keys before).map Entry.index
  rw [parsed_indices _ _ ok,List.zipIdx_map_snd] at p
  exact p

theorem unique_slots (rows : List Json) (keys : List Entry)
    (ok : rows.zipIdx.mapM entry = .ok keys) : (indices keys).Nodup := by
  exact (permutation _ _ ok).nodup_iff.mpr (List.nodup_range' 1 (by decide))

theorem wire (rows : List Json) (keys : List Entry)
    (ok : rows.zipIdx.mapM entry = .ok keys) :
    plan (.arr rows) = .ok (.arr ((indices keys).map fun (i : Nat) => .num i)) := by
  simp [plan,ok,bind,Except.bind,pure,Except.pure]

theorem scalar_first (i j a b : Nat) :
    before ⟨i,false,a⟩ ⟨j,true,b⟩ = true := by
  simp only [before,Entry.priority,decide_eq_true_eq,List.cons_le_cons_iff]
  simp <;> omega

theorem locale_tiebreak (i j rank : Nat) (obj : Bool) :
    before ⟨i,obj,rank⟩ ⟨j,obj,rank⟩ = true ↔ i ≤ j := by
  simp only [before,Entry.priority,decide_eq_true_eq,List.cons_le_cons_iff]
  simp <;> omega

theorem compact (read : String → Bool) (h : read "infer" = false) (f : read "formatted" = false) :
    follow read (layout.encode id Json.str) = .str "compact" := by
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [layout,Tree.run,h,f]

theorem malformed (b : Bool) (xs : List Json) :
    plan (.arr (.bool b :: xs)) = .error invalid := by
  simp [plan,List.mapM_cons,List.zipIdx,entry,bind,Except.bind]
  rfl

end Vnpm.Api.ArbLockFormat
