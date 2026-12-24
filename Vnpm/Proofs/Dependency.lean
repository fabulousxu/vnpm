import Vnpm.Graph.Dependency
import Vnpm.Proofs.KeyCompatibility

namespace Vnpm.Graph.Dependency

def Unique (ds : List Dependency) := ds.Pairwise fun a b => a.indexKey ≠ b.indexKey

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
  ds.filter (·.indexKey != d.indexKey) ++ [d]

def Fixed (ds : List Dependency) (fixed : Std.HashSet String) : Prop :=
  ∀ k, k ∈ fixed ↔ ∃ w ∈ ds, w.indexKey = k ∧ w.kind = .workspace

theorem fixed_move {ds : List Dependency} {fixed : Std.HashSet String} (ok : Fixed ds fixed)
    (d : Dependency) (fresh : d.indexKey ∉ fixed) :
    Fixed (moveLast ds d) (if d.kind = .workspace then fixed.insert d.indexKey else fixed) := by
  intro k
  have next : k ∈ (if d.kind = .workspace then fixed.insert d.indexKey else fixed) ↔
      k ∈ fixed ∨ (d.indexKey = k ∧ d.kind = .workspace) := by
    split <;> rename_i h <;> simp [Std.HashSet.mem_insert, h, or_comm]
  rw [next]
  constructor
  · rintro (old | ⟨eq, wk⟩)
    · obtain ⟨w, mem, eq, wk⟩ := (ok k).mp old
      have diff : w.indexKey ≠ d.indexKey := fun same => fresh (same ▸ eq.symm ▸ old)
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
        (fun x => x.indexKey == d.indexKey && x.kind == .workspace) = true ↔ d.indexKey ∈ fixed := by
      simp [List.any_eq_true, ok d.indexKey]
    rw [eligibleRev, List.foldl_cons, attach]
    by_cases key : d.indexKey ∈ fixed
    · rw [ite_eq_left key, ite_eq_left (lock.mpr key)]
      exact ih fixed acc ok
    · rw [ite_eq_right key, ite_eq_right (mt lock.mp key)]
      have next := fixed_move ok d key
      have keep := ih (if d.kind = .workspace then fixed.insert d.indexKey else fixed) (d :: acc)
        (by simpa [List.foldl_append] using next)
      simpa [List.foldl_append, moveLast] using keep

theorem latest_spec (ds : List Dependency) (seen : Std.HashSet String) (acc : List Dependency) :
    latest ds seen acc =
      (ds.reverse.foldl moveLast []).filter (fun x => !seen.contains x.indexKey) ++ acc := by
  induction ds generalizing seen acc with
  | nil => simp [latest]
  | cons d ds ih =>
    rw [latest, List.reverse_cons, List.foldl_append, List.foldl_cons, List.foldl_nil]
    simp only [moveLast, List.filter_append, List.filter_filter]
    by_cases known : d.indexKey ∈ seen
    · have present : seen.contains d.indexKey = true := Std.HashSet.contains_iff_mem.mpr known
      rw [ite_eq_left known, ih]
      have tail : [d].filter (fun x => !seen.contains x.indexKey) = [] := by simp [present]
      rw [tail, List.append_nil]
      congr 1
      apply List.filter_congr
      intro x _
      by_cases same : x.indexKey = d.indexKey
      · simp [same, present]
      · simp [bne_iff_ne.mpr same]
    · have absent : seen.contains d.indexKey = false := by simpa using known
      rw [ite_eq_right known, ih]
      have tail : [d].filter (fun x => !seen.contains x.indexKey) = [d] := by simp [absent]
      rw [tail, List.append_assoc, List.singleton_append]
      congr 1
      apply List.filter_congr
      intro x _
      by_cases same : x.indexKey = d.indexKey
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
      have neq : w.indexKey ≠ d.indexKey := by
        intro eq
        exact h (List.any_eq_true.mpr ⟨w, hin, by simp [hw, eq]⟩)
      exact List.mem_append_left _ (List.mem_filter.mpr ⟨hin, by simp [neq]⟩)

theorem new_wins (ds : List Dependency) (d : Dependency)
    (h : ∀ old ∈ ds, old.indexKey = d.indexKey → old.kind ≠ .workspace) :
    attach ds d = ds.filter (·.indexKey != d.indexKey) ++ [d] := by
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
      if ds.any (fun old => (slotKey old.name) == (slotKey d.name) && old.kind == .workspace) then ds
      else ds.filter (fun old => (slotKey old.name) != (slotKey d.name)) ++ [d] := by
  simp only [attach,indexKey_eq]

theorem assemble_by_name (ds : List Dependency) :
    assemble ds = ds.foldl (fun acc d =>
      if acc.any (fun old => (slotKey old.name) == (slotKey d.name) && old.kind == .workspace) then acc
      else acc.filter (fun old => (slotKey old.name) != (slotKey d.name)) ++ [d]) [] := by
  rw [assemble_eq_foldl]
  congr 1
  funext acc d
  exact attach_by_name acc d

theorem assemble_names_unique (ds : List Dependency) :
    ((assemble ds).map (fun d => (slotKey d.name))).Nodup := by
  rw [List.Nodup,List.pairwise_map]
  simpa only [Unique,indexKey_eq] using assemble_unique ds

theorem assemble_ascii_names_unique (ds : List Dependency) :
    ((assemble ds).map (fun d => d.name.toLower)).Nodup := by
  have unique := assemble_names_unique ds
  rw [List.Nodup,List.pairwise_map] at unique ⊢
  exact unique.imp fun neq eq => neq (slotKey_congr eq)

theorem insertion_order (ds : List Dependency) :
    registerWorkspaces .insertion ds = ds.foldl moveLast [] := by
  simp [registerWorkspaces,latest_spec]

theorem insert_last (ds : List Dependency) (last : Dependency) :
    registerWorkspaces .insertion (ds ++ [last]) =
      (registerWorkspaces .insertion ds).filter
        (fun d => slotKey d.name != slotKey last.name) ++ [last] := by
  simp [insertion_order, List.foldl_append, moveLast, indexKey_eq]

theorem insertion_survives (ds rest : List Dependency) (entry : Dependency)
    (final : ∀ d ∈ rest, slotKey d.name ≠ slotKey entry.name) :
    entry ∈ registerWorkspaces .insertion (ds ++ entry :: rest) := by
  rw [insertion_order, List.foldl_append, List.foldl_cons]
  have keep (acc : List Dependency) (mem : entry ∈ acc)
      (tail : List Dependency) (h : ∀ d ∈ tail, slotKey d.name ≠ slotKey entry.name) :
      entry ∈ tail.foldl moveLast acc := by
    induction tail generalizing acc with
    | nil => exact mem
    | cons d tail ih =>
      have neq := Ne.symm (h d List.mem_cons_self)
      apply ih
      · simp [moveLast, mem, indexKey_eq, neq]
      · exact fun d seen => h d (List.mem_cons_of_mem _ seen)
  exact keep _ (by simp [moveLast]) rest final

theorem insertion_unique (ds : List Dependency) :
    Unique (registerWorkspaces .insertion ds) := by
  rw [insertion_order]
  suffices ∀ xs, Unique xs → Unique (ds.foldl moveLast xs) from this [] (by simp [Unique])
  induction ds with
  | nil => exact fun _ h => h
  | cons d ds ih =>
    intro xs ok
    apply ih
    unfold moveLast Unique
    exact List.pairwise_append.mpr ⟨ok.filter _,by simp,by simp⟩

theorem indexKey_equiv (a b : Dependency) :
    a.indexKey = b.indexKey ↔ JS.lower (JS.Nfkd.normalize a.name) =
      JS.lower (JS.Nfkd.normalize b.name) := by
  rw [indexKey_eq,indexKey_eq]
  rfl

end Vnpm.Graph.Dependency
