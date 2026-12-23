import Vnpm.Api.ArbHiddenLock
import Vnpm.Proofs.Hidden

namespace Vnpm.Api.ArbHiddenLock
open Lockfile.Hidden

theorem usable_iff (loc : String) (start changed : Int) (listed : Bool) :
    visit loc start changed listed = .arr [.bool (container loc),.null] ↔
      changed ≤ start + tolerance ∧ (container loc ∨ listed) := by
  cases listed <;> cases c : container loc <;>
    by_cases old : changed > start + tolerance <;> simp [visit,Fact.problem,old,c] <;> omega

theorem boundary (loc : String) (start : Int) :
    visit loc start (start+10) true = .arr [.bool (container loc),.null] := by
  rw [usable_iff]
  simp [tolerance]

theorem newer_first (loc : String) (start changed : Int) (present : Bool)
    (late : changed > start + tolerance) :
    visit loc start changed present =
    .arr [.bool (container loc),.str ("out of date, updated: " ++ loc)] := by
  simp [visit,Fact.problem,late]

theorem fresh_unlisted (loc : String) (start changed : Int)
    (early : changed ≤ start + tolerance) (pkg : container loc = false) :
    visit loc start changed false =
    .arr [.bool false,.str ("missing from lockfile: " ++ loc)] := by
  have h : ¬changed > start + tolerance := by omega
  simp [visit,Fact.problem,pkg,h]

theorem finished_iff (observed locations : List String) :
    finish observed locations = .null ↔ ∀ loc ∈ locations, loc ∈ observed := by
  have criterion : missing (observed.map Fact.seen) locations = none ↔
      ∀ loc ∈ locations, loc ∈ observed := by
    rw [missing_iff]
    constructor
    · intro h loc member
      obtain ⟨f,seen,eq⟩ := h loc member
      obtain ⟨name,lookup,rfl⟩ := List.mem_map.mp seen
      simp [Fact.location?] at eq
      exact eq ▸ lookup
    · intro h loc member
      exact ⟨Fact.seen loc,List.mem_map.mpr ⟨loc,h loc member,rfl⟩,rfl⟩
  rw [← criterion]
  unfold finish
  cases missing _ _ <;> simp

theorem absent_first (observed rest : List String) (loc : String) (h : loc ∉ observed) :
    finish observed (loc :: rest) = .str ("missing from node_modules: " ++ loc) := by
  simp [finish,missing,List.find?,Std.HashSet.contains_ofList,Fact.location?,h]

theorem ignore_observation_order (xs ys locations : List String) (perm : xs.Perm ys) :
    finish xs locations = .null ↔ finish ys locations = .null := by
  simp only [finished_iff,perm.mem_iff]

theorem no_extra_duplicates (fields : Json.Fields) :
    (extra (.obj fields)).dirs.Nodup := by
  have loop (l acc : List String) (nodup : acc.Nodup) :
      (List.eraseDupsBy.loop (· == ·) l acc).Nodup := by
    induction l generalizing acc with
    | nil => exact (List.reverse_perm acc).nodup_iff.mpr nodup
    | cons x xs ih =>
      unfold List.eraseDupsBy.loop
      split
      · exact ih acc nodup
      · next h =>
        apply ih
        exact List.nodup_cons.mpr ⟨fun m => Bool.false_ne_true (h.symm.trans (List.any_eq_true.mpr ⟨x,m,by simp⟩)),nodup⟩
  have unique (xs : List String) : xs.eraseDups.Nodup := loop xs [] (by simp)
  unfold extra
  simp [unique]

theorem invalid_observed (x : Bool) (locs : List Json) :
    plan (.arr [.str "finish",.arr [.bool x],.arr locs]) = .error invalid := by rfl

theorem invalid_rows (rows : List Json) :
    plan (.arr [.str "extra",.arr rows]) = .error invalid := by rfl

end Vnpm.Api.ArbHiddenLock
