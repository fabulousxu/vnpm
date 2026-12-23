import Vnpm.Api.ArbReifySparse
import Vnpm.Proofs.ApiArbReifyPath

namespace Vnpm.Api.ArbReifySparse
open ArbDecision Install

theorem wire_obstacle (read : String → Bool) :
    follow read (rules.get "obstacle") =
      .bool (read "exists" && read "other") := by
  change follow read (obstacle.encode id Json.bool) = _
  simp [obstacle,ArbNodeFlags.wire_any]

theorem wire_cleanup (read : String → Bool) :
    follow read (rules.get "cleanup") =
      .bool (read "strict" && read "failed") := by
  change follow read (cleanup.encode id Json.bool) = _
  simp [cleanup,ArbNodeFlags.wire_any]

theorem wire_leaf (read : String → Bool) :
    follow read (rules.get "leaf") =
      .bool ((read "add" || read "change") && read "new" && read "ordinary") := by
  change follow read (leaf.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (leaf.run read) = _
  cases a : read "add" <;> cases c : read "change" <;>
    simp [leaf,Tree.run,a,c,ArbNodeFlags.alternatives_run,ArbNodeFlags.anyOf_run]

theorem ignore_removed (read : String → Bool)
    (a : read "add" = false) (c : read "change" = false) :
    leaf.trace read = ["add","change"] ∧ follow read (rules.get "leaf") = .bool false := by
  simp [wire_leaf,a,c,leaf,alternatives,requireAll,Tree.trace]

theorem repeated (read : String → Bool) (prior : read "new" = false) :
    "ordinary" ∉ leaf.trace read ∧ follow read (rules.get "leaf") = .bool false := by
  cases a : read "add" <;> cases c : read "change" <;>
    simp [wire_leaf,a,c,prior,leaf,alternatives,anyOf,requireAll,Tree.trace]

theorem parts_iff (path : String) (xs : List Json) :
    plan (.arr [.str "path",.str path]) = .ok (.arr xs) ↔
      ArbReifyPath.entry path = true ∧ (path.splitOn "/").map Json.str = xs := by
  simp only [plan,parts]
  split <;> simp_all

theorem no_parent (path : String) (xs : List Json)
    (ok : plan (.arr [.str "path",.str path]) = .ok (.arr xs)) :
    .str ".." ∉ xs := by
  obtain ⟨valid,rfl⟩ := (parts_iff path xs).mp ok
  intro h
  obtain ⟨part,mem,e⟩ := List.mem_map.mp h
  exact (ArbReifyPath.components path part valid mem).1 (Json.str.inj e)

theorem deepest_perm (paths : List String) : (deepest paths).Perm paths :=
  List.mergeSort_perm paths before

theorem deepest_order (paths : List String) :
    (deepest paths).Pairwise (fun a b => before a b = true) := by
  apply List.pairwise_mergeSort
  · simp only [before,decide_eq_true_eq]
    exact fun _ _ _ ab bc => Nat.le_trans bc ab
  · simp only [before,Bool.or_eq_true,decide_eq_true_eq]
    exact fun _ _ => Nat.le_total _ _

theorem links_order (paths : List String) :
    plan (.arr [.str "links",.arr (paths.map Json.str)]) =
      .ok (.arr ((deepest paths).map Json.str)) := by
  have h : (paths.map Json.str).mapM Json.string? = some paths := by
    induction paths with
    | nil => rfl
    | cons a as ih =>
      rw [List.map_cons,List.mapM_cons,ih]
      rfl
  simp only [plan,h]
  rfl

end Vnpm.Api.ArbReifySparse
