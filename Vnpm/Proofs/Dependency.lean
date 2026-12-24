import Vnpm.Graph.Dependency

namespace Vnpm.Graph.Dependency

def Unique (ds : List Dependency) := ds.Pairwise fun a b => a.key ≠ b.key

theorem attach_unique {ds : List Dependency} (h : Unique ds) (d : Dependency) :
    Unique (attach ds d) := by
  unfold attach
  split
  · exact h
  · refine List.pairwise_append.mpr ⟨h.filter _, by simp, ?_⟩
    intro a ha b hb
    obtain rfl := List.mem_singleton.mp hb
    simpa using (List.mem_filter.mp ha).2

/-- Sequential move-to-end semantics once workspace conflicts have been removed. -/
def moveLast (ds : List Dependency) (d : Dependency) :=
  ds.filter (·.key != d.key) ++ [d]

def Fixed (ds : List Dependency) (fixed : Std.HashSet String) : Prop :=
  ∀ k, k ∈ fixed ↔ ∃ w ∈ ds, w.key = k ∧ w.kind = .workspace

theorem fixed_move {ds : List Dependency} {fixed : Std.HashSet String} (ok : Fixed ds fixed)
    (d : Dependency) (fresh : d.key ∉ fixed) :
    Fixed (moveLast ds d) (if d.kind = .workspace then fixed.insert d.key else fixed) := by
  intro k
  have next : k ∈ (if d.kind = .workspace then fixed.insert d.key else fixed) ↔
      k ∈ fixed ∨ (d.key = k ∧ d.kind = .workspace) := by
    split <;> rename_i h <;> simp [Std.HashSet.mem_insert, h, or_comm]
  rw [next]
  constructor
  · rintro (old | ⟨eq, wk⟩)
    · obtain ⟨w, mem, eq, wk⟩ := (ok k).mp old
      have diff : w.key ≠ d.key := fun same => fresh (same ▸ eq.symm ▸ old)
      exact ⟨w, List.mem_append_left _ (List.mem_filter.mpr ⟨mem, by simp [diff]⟩), eq, wk⟩
    · exact ⟨d, List.mem_append_right _ (by simp), eq, wk⟩
  · rintro ⟨w, mem, eq, wk⟩
    rcases List.mem_append.mp mem with h | h
    · exact .inl ((ok k).mpr ⟨w, (List.mem_filter.mp h).1, eq, wk⟩)
    · obtain rfl := List.mem_singleton.mp h
      exact .inr ⟨eq, wk⟩

theorem eligibleRev_spec (ds : List Dependency) (fixed : Std.HashSet String)
    (acc : List Dependency) (ok : Fixed (acc.reverse.foldl moveLast []) fixed) :
    (eligibleRev ds fixed acc).reverse.foldl moveLast [] =
      ds.foldl attach (acc.reverse.foldl moveLast []) := by
  induction ds generalizing fixed acc with
  | nil => rfl
  | cons d ds ih =>
    have lock : (acc.reverse.foldl moveLast []).any
        (fun x => x.key == d.key && x.kind == .workspace) = true ↔ d.key ∈ fixed := by
      simp [List.any_eq_true, ok d.key]
    rw [eligibleRev, List.foldl_cons, attach]
    by_cases key : d.key ∈ fixed
    · rw [ite_eq_left key, ite_eq_left (lock.mpr key)]
      exact ih fixed acc ok
    · rw [ite_eq_right key, ite_eq_right (mt lock.mp key)]
      have next := fixed_move ok d key
      have keep := ih (if d.kind = .workspace then fixed.insert d.key else fixed) (d :: acc)
        (by simpa [List.foldl_append] using next)
      simpa [List.foldl_append, moveLast] using keep

theorem latest_spec (ds : List Dependency) (seen : Std.HashSet String) (acc : List Dependency) :
    latest ds seen acc =
      (ds.reverse.foldl moveLast []).filter (fun x => !seen.contains x.key) ++ acc := by
  induction ds generalizing seen acc with
  | nil => simp [latest]
  | cons d ds ih =>
    rw [latest, List.reverse_cons, List.foldl_append, List.foldl_cons, List.foldl_nil]
    simp only [moveLast, List.filter_append, List.filter_filter]
    by_cases known : d.key ∈ seen
    · have present : seen.contains d.key = true := Std.HashSet.contains_iff_mem.mpr known
      rw [ite_eq_left known, ih]
      have tail : [d].filter (fun x => !seen.contains x.key) = [] := by simp [present]
      rw [tail, List.append_nil]
      congr 1
      apply List.filter_congr
      intro x _
      by_cases same : x.key = d.key
      · simp [same, present]
      · simp [bne_iff_ne.mpr same]
    · have absent : seen.contains d.key = false := by simpa using known
      rw [ite_eq_right known, ih]
      have tail : [d].filter (fun x => !seen.contains x.key) = [d] := by simp [absent]
      rw [tail, List.append_assoc, List.singleton_append]
      congr 1
      apply List.filter_congr
      intro x _
      by_cases same : x.key = d.key
      · simp [Std.HashSet.contains_insert, same]
      · simp [Std.HashSet.contains_insert, bne_iff_ne.mpr same, beq_eq_false_iff_ne.mpr (Ne.symm same)]

theorem assemble_eq_foldl (ds : List Dependency) :
    assemble ds = ds.foldl attach [] := by
  have first := eligibleRev_spec ds {} [] (by simp [Fixed])
  rw [assemble, latest_spec, List.filter_eq_self.mpr (by simp)]
  simpa using first

theorem assemble_unique (declared : List Dependency) : Unique (assemble declared) := by
  rw [assemble_eq_foldl]
  suffices ∀ ds, Unique ds → Unique (declared.foldl attach ds) from this [] (by simp [Unique])
  induction declared with
  | nil => exact fun _ h => h
  | cons d tail ih => exact fun _ h => ih _ (attach_unique h d)

theorem workspace_survives {w : Dependency} (hw : w.kind = .workspace)
    (more : List Dependency) (ds : List Dependency) (hin : w ∈ ds) :
    w ∈ more.foldl attach ds := by
  induction more generalizing ds with
  | nil => exact hin
  | cons d tail ih =>
    apply ih
    unfold attach
    split
    · exact hin
    · rename_i h
      have neq : w.key ≠ d.key := by
        intro eq
        exact h (List.any_eq_true.mpr ⟨w, hin, by simp [hw, eq]⟩)
      exact List.mem_append_left _ (List.mem_filter.mpr ⟨hin, by simp [neq]⟩)

theorem new_wins (ds : List Dependency) (d : Dependency)
    (h : ∀ old ∈ ds, old.key = d.key → old.kind ≠ .workspace) :
    attach ds d = ds.filter (·.key != d.key) ++ [d] := by
  unfold attach
  split
  · rename_i h'
    obtain ⟨a, ha, test⟩ := List.any_eq_true.mp h'
    simp at test
    exact (h a ha test.1 test.2).elim
  · rfl

/-- The cached field adds no observable distinction between declarations. -/
theorem eq_fields (a b : Dependency) :
    a = b ↔ a.name = b.name ∧ a.spec = b.spec ∧ a.kind = b.kind ∧
      a.accept = b.accept ∧ a.original = b.original := by
  cases a
  cases b
  simp
  grind

theorem attach_by_name (ds : List Dependency) (d : Dependency) :
    attach ds d =
      if ds.any (fun old => old.name.toLower == d.name.toLower && old.kind == .workspace) then ds
      else ds.filter (fun old => old.name.toLower != d.name.toLower) ++ [d] := by
  simp only [attach,key_eq]

theorem assemble_by_name (ds : List Dependency) :
    assemble ds = ds.foldl (fun acc d =>
      if acc.any (fun old => old.name.toLower == d.name.toLower && old.kind == .workspace) then acc
      else acc.filter (fun old => old.name.toLower != d.name.toLower) ++ [d]) [] := by
  rw [assemble_eq_foldl]
  congr 1
  funext acc d
  exact attach_by_name acc d

theorem assemble_names_unique (ds : List Dependency) :
    ((assemble ds).map (fun d => d.name.toLower)).Nodup := by
  rw [List.Nodup,List.pairwise_map]
  simpa only [Unique,key_eq] using assemble_unique ds

end Vnpm.Graph.Dependency
