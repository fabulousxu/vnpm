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

namespace Vnpm.Workspaces.Pattern

theorem siblings_perm (entries : List α) (name : α → String) :
    (siblings entries name).Perm entries := List.mergeSort_perm ..

theorem siblings_order (entries : List α) (name : α → String) :
    (siblings entries name).Pairwise fun a b => name a ≤ name b := by
  simpa only [siblings,decide_eq_true_eq] using List.pairwise_mergeSort
    (le := fun a b => name a <= name b)
    (fun a b c => by simp only [decide_eq_true_eq]; exact Std.le_trans)
    (fun a b => by simp [Std.le_total]) entries

theorem names_first (names : List String) (key : String) :
    (normalized names)[key]? =
      names.find? (fun s => JS.Nfkd.normalize s == key) := by
  rw [normalized,Std.HashMap.ofList_eq_insertMany_empty,Std.HashMap.getElem?_insertMany_list]
  simp only [List.findSomeRev?_eq_findSome?_reverse,List.map_reverse,List.reverse_reverse,
    Std.HashMap.getElem?_empty,Option.or_none]
  induction names with
  | nil => rfl
  | cons s names ih =>
    by_cases eq : JS.Nfkd.normalize s = key
    · simp [eq]
    · simp only [List.map_cons,List.findSome?_cons,List.find?_cons,beq_eq_false_iff_ne.mpr eq,
        Bool.false_eq_true,↓reduceIte]
      exact ih

theorem exact_entry {entries : List α} {name : α → String} {s : String} {e : α}
    (found : (Std.HashMap.ofList (entries.map fun x => (name x,x)))[s]? = some e) :
    e ∈ entries ∧ name e = s := by
  rw [Std.HashMap.ofList_eq_insertMany_empty,Std.HashMap.getElem?_insertMany_list] at found
  simp only [List.findSomeRev?_eq_findSome?_reverse,Std.HashMap.getElem?_empty,Option.or_none] at found
  obtain ⟨p,hp,h⟩ := List.exists_of_findSome?_eq_some found
  obtain ⟨x,hx,rfl⟩ := List.mem_map.mp (List.mem_reverse.mp hp)
  simp at h
  exact h.2 ▸ ⟨hx,h.1⟩

theorem enumerate_subset (states : List Cursor) (entries : List α) (name : α → String) :
    enumerate states entries name ⊆ entries := by
  intro e mem
  apply (siblings_perm entries name).subset
  unfold enumerate at mem
  dsimp only at mem
  split at mem
  · exact mem
  · rcases List.mem_append.mp mem with later | exactName
    · split at later
      · contradiction
      · exact (List.mem_filter.mp later).1
    · obtain ⟨s,_,h⟩ := List.mem_filterMap.mp (List.mem_reverse.mp exactName)
      split at h
      · exact (exact_entry h).1
      · contradiction

theorem enumeration_only_wildcards (states : List Cursor) (entries : List α) (name : α → String)
    (wild : literals states = []) :
    enumerate states entries name = siblings entries name := by
  simp [enumerate,wild]

theorem literal_entry (states : List Cursor) (entries : List α) (name : α → String)
    (s : String) (first : (literals states).find? (fun n =>
      JS.Nfkd.normalize n == JS.Nfkd.normalize s) = some s)
    (present : s ∈ entries.map name) :
    ∃ e ∈ enumerate states entries name, name e = s := by
  have used : s ∈ literals states := List.mem_of_find?_eq_some first
  have notEmpty : (literals states).isEmpty = false := List.isEmpty_eq_false_iff.mpr
    (List.ne_nil_of_mem used)
  let xs := siblings entries name
  let table := Std.HashMap.ofList (xs.map fun x => (name x,x))
  have has : s ∈ table := by
    rw [Std.HashMap.mem_ofList]
    simpa [List.map_map,Function.comp_def] using ((siblings_perm entries name).map name).mem_iff.mpr present
  obtain ⟨e,hit⟩ := Option.isSome_iff_exists.mp (Std.HashMap.mem_iff_isSome_getElem?.mp has)
  refine ⟨e,?_,(exact_entry hit).2⟩
  unfold enumerate
  simp only [notEmpty,Bool.false_eq_true,↓reduceIte]
  apply List.mem_append_right
  apply List.mem_reverse.mpr
  refine List.mem_filterMap.mpr ⟨s,List.mem_eraseDups.mpr used,?_⟩
  rw [names_first,first]
  simpa using hit

end Vnpm.Workspaces.Pattern
