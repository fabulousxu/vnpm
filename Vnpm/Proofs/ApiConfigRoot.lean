import Vnpm.Api.ConfigRoot

namespace Vnpm.Api.ConfigRoot

open Config

theorem cutoff (s : Search) (dir : String) (found : dir ∈ directories s) :
    dir ∈ Path.ancestors s.cwd ∧ some dir ≠ s.stop := by
  unfold directories at found
  generalize Path.ancestors s.cwd = dirs at *
  induction dirs with
  | nil => simp at found
  | cons d ds ih =>
    by_cases h : some d = s.stop
    · simp [h] at found
    · simp [h] at found
      rcases found with rfl | tail
      · exact ⟨List.mem_cons_self,h⟩
      · exact ⟨List.mem_cons_of_mem _ (ih tail).1,(ih tail).2⟩

theorem nearest (s : Search) (ms : List Marker) (fresh : s.previous = none) :
    (locate s ms).dir.getD s.cwd = localBase s.cwd none ms := by
  induction ms with
  | nil => simp [locate,fresh,localBase]
  | cons m ms ih =>
    cases h : m.isProject <;>
      simp [locate,fresh,localBase,h] at *
    exact ih

theorem disabled (s : Search) (ms : List Marker) (fresh : s.previous = none)
    (global : s.disabled = true) : (locate s ms).candidates = [] := by
  simp only [locate,fresh]
  split <;> simp [global]

theorem previous_preserved (s : Search) (ms : List Marker) (dir : String)
    (old : s.previous = some dir) :
    (locate s ms).dir = some dir ∧ (locate s ms).pkg = none := by simp [locate,old]

theorem parent_candidates (s : Search) (ms : List Marker) (fresh : s.previous = none)
    (enabled : s.disabled = false) :
    (locate s ms).candidates = (ms.dropWhile (!·.isProject)).tail := by
  simp only [locate,fresh]
  split <;> simp_all

theorem member_required (dir root : String) (members : List Workspaces.Member) :
    promote dir root members = some root ↔ ∃ m ∈ members, m.path = dir := by
  simp [promote,Workspaces.promote,List.any_eq_true]

theorem ignored_iff (global same : Bool) : file global same = none ↔
    global = false ∧ same = false := by cases global <;> cases same <;> decide

theorem global_first (same : Bool) :
    project (.arr [.bool true,.bool same]) = .ok (.str "(global mode enabled, ignored)") := by rfl

end Vnpm.Api.ConfigRoot
