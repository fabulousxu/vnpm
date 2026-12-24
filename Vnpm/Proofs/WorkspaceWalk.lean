import Vnpm.Config.WorkspaceWalk
import Vnpm.Proofs.WorkspacePattern

namespace Vnpm.Workspaces.Pattern

deriving instance ReflBEq, LawfulBEq for Cursor

theorem visit_iff (states : List Cursor) (name : String) (link : Bool) (next : Cursor) :
    next ∈ visit states name link ↔ name ≠ "node_modules" ∧
      ∃ s ∈ states, next ∈ follow link name s.first s.rest := by
  by_cases h : name = "node_modules" <;> simp [visit,h,List.mem_eraseDups]

theorem leading_link (name : String) (rest : State) :
    follow true name true (.recursive :: rest) = follow true name false rest := by
  simp [follow]

theorem inner_link {name : String} (rest : State) (seen : visible name) :
    follow true name false (.recursive :: rest) =
      ⟨false,rest⟩ :: follow true name false rest := by
  simp [follow,seen]

theorem follow_bound (name : String) (link : Bool) (first : Bool) (state : State) (next : Cursor)
    (reached : next ∈ follow link name first state) :
    next.rest.length + (if link then 1 else 0) ≤ state.length := by
  induction state generalizing first with
  | nil => simp [follow] at reached
  | cons part tail ih =>
    cases part <;> simp [follow] at reached <;> grind

theorem visit_bound (states : List Cursor) (name : String) (link : Bool) (next : Cursor)
    (reached : next ∈ visit states name link) :
    ∃ prior ∈ states, next.rest.length + (if link then 1 else 0) ≤ prior.rest.length := by
  obtain ⟨_,s,hs,h⟩ := (visit_iff ..).mp reached
  exact ⟨s,hs,follow_bound _ _ _ _ _ h⟩

theorem link_consumes (states : List Cursor) (name : String) (next : Cursor)
    (reached : next ∈ deeper (visit states name true)) :
    ∃ prior ∈ states, 0 < next.rest.length ∧ next.rest.length < prior.rest.length := by
  obtain ⟨inside,positive⟩ := List.mem_filter.mp reached
  obtain ⟨s,hs,h⟩ := visit_bound _ _ _ _ inside
  simp at positive h
  exact ⟨s,hs,List.length_pos_iff.mpr positive,h⟩

theorem empty_link {state : State} {name : String} {first : Bool}
    (empty : follow false name first state = []) : follow true name first state = [] := by
  induction state generalizing first with
  | nil => rfl
  | cons part tail ih =>
    cases part <;> simp [follow] at empty ⊢ <;> grind

theorem prune_link (states : List Cursor) (name : String)
    (empty : visit states name false = []) : visit states name true = [] := by
  rw [List.eq_nil_iff_forall_not_mem] at empty ⊢
  intro next hit
  obtain ⟨key,s,hs,h⟩ := (visit_iff ..).mp hit
  have none : follow false name s.first s.rest = [] := by
    rw [List.eq_nil_iff_forall_not_mem]
    exact fun n member => empty n ((visit_iff ..).mpr ⟨key,s,hs,member⟩)
  rw [empty_link none] at h
  contradiction

end Vnpm.Workspaces.Pattern
