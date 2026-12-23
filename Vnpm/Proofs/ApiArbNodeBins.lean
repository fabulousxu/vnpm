import Vnpm.Api.ArbNodeBins
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbNodeBins
open ArbDecision

theorem no_top_local (read : String → Bool) :
    follow read (skip.encode id Json.bool) = .bool (read "top" && !read "global") := by
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases t : read "top" <;> cases g : read "global" <;> simp [skip,Tree.run,t,g]

theorem local_folder (windows : Bool) :
    folder false windows = ".bin" ∧ includeManuals false windows = false := by
  exact ⟨rfl,rfl⟩

theorem suffix_count (windows : Bool) :
    (suffixes windows).length = if windows then 3 else 1 := by cases windows <;> rfl

theorem manual_iff (top windows : Bool) :
    includeManuals top windows = true ↔ top = true ∧ windows = false := by
  simp [includeManuals]

theorem accept_key (name : String) :
    permitted name = true ↔ name ≠ "" ∧ name ≠ "." ∧ name ≠ ".." ∧ name ≠ "__proto__" := by
  simp [permitted,and_assoc]

theorem entry_iff (name value : String) (p : String × Json) :
    entry name value = some p ↔ permitted (key name) = true ∧
      (Config.Path.components (value.replace "\\" "/")).isEmpty = false ∧ p = (key name,.str value) := by
  unfold entry
  cases a : permitted (key name) <;>
    cases b : (Config.Path.components (value.replace "\\" "/")).isEmpty <;>
    simp [a,guard,eq_comm] <;> exact nofun

theorem invalid_key (name value : String) (h : permitted (key name) = false) :
    entry name value = none := by
  simp [entry,h,guard]

theorem empty_target (name value : String) (h : Config.Path.components (value.replace "\\" "/") = []) :
    entry name value = none := by
  cases a : permitted (key name) <;> simp [entry,a,h,guard]

theorem page_leaf (path dir name : String) (h : page (.str path) = some (dir,name)) :
    name = leaf path := by
  simp [page,Option.bind_eq_some_iff,Json.string?] at h
  grind

theorem invalid_page (path : String) (h : page (.str path) = none) :
    plan (.arr [.str "page",.str path]) = .ok .null := by simp [plan,h]

theorem malformed_entry (top windows : Bool) (rest : List Json) :
    plan (.arr [.bool top,.bool windows,.arr (.null :: rest)]) = .error invalid := by rfl

end Vnpm.Api.ArbNodeBins
