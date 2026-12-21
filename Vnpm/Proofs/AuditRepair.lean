import Vnpm.Audit.Repair

namespace Vnpm.Audit.Repair

open Config Graph Resolver

theorem eligible (t : Tree) (loc name : String) :
    owned t loc name = true ↔
      (∃ node, t.node? loc = some node ∧ (node.isRoot = true ∨ node.workspace = true)) ∧
      ∃ edge ∈ t.edgesOut loc, edge.name = name ∧ edge.kind ≠ .workspace := by
  simp [owned,Option.any_eq_true,List.any_eq_true]

theorem matching (e : Evidence) (name version : String) (h : provided e name version = true) :
    e.name = name ∧ Package.Name.validOld name = true ∧
    (∃ v, SemVer.parse version = some v) ∧
    ((e.pack.get "versions").get version).text "name" = name ∧
    ((e.pack.get "versions").get version).text "version" = version := by
  simpa [provided,Option.isSome_iff_exists,and_assoc] using h

theorem checked (t : Tree) (e : Evidence) (loc : String) (edit : Replacement)
    (h : replacement t e loc = .ok (some edit)) :
    edit.location = loc ∧ owned t loc edit.name = true ∧ provided e edit.name edit.version = true ∧
    ∃ major, e.fix = .force edit.name edit.version major := by
  unfold replacement at h
  split at h
  · simp at h
  · simp at h
  split at h <;> try contradiction
  simp at h
  subst edit
  simp_all

theorem selected (cfg : Layers) (t : Tree) (e : Evidence) (loc : String)
    (edit : Replacement) (msg : String)
    (h : propose cfg t (e,loc) = .ok (some edit,msg)) :
    replacement t e loc = .ok (some edit) := by
  simp only [propose] at h
  split at h <;> try contradiction
  split at h
  · simp at h
  split at h <;> try contradiction
  simp_all

theorem map_source {α β : Type} (f : α → Except String β) (xs : List α)
    (ys : List β) (y : β) (h : xs.mapM f = .ok ys) (hy : y ∈ ys) :
    ∃ x ∈ xs, f x = .ok y := by
  induction xs generalizing ys with
  | nil =>
    simp [List.mapM_nil,pure,Except.pure] at h
    subst ys
    contradiction
  | cons x xs ih =>
    rw [List.mapM_cons] at h
    cases hx : f x <;> cases hxs : xs.mapM f <;>
      simp [hx,hxs,bind,Except.bind,pure,Except.pure] at h
    subst ys
    rcases List.mem_cons.mp hy with hy | hy
    · subst y
      exact ⟨x, by simp, hx⟩
    · obtain ⟨a,mem,eq⟩ := ih _ hxs hy
      exact ⟨a, List.mem_cons_of_mem _ mem, eq⟩

theorem declared (cfg : Layers) (t : Tree) (s : Analysis) (result : Plan)
    (h : plan cfg t s = .ok result) (edit : Replacement) (mem : edit ∈ result.edits) :
    cfg.read .cli "force" = some (.flag true) ∧ owned t edit.location edit.name = true ∧
    ∃ e ∈ s.items, edit.location ∈ e.tops ∧ provided e edit.name edit.version = true ∧
      ∃ major, e.fix = .force edit.name edit.version major := by
  simp only [plan] at h
  split at h
  · simp at h
    subst result
    simp [initial] at mem
  next yes =>
    split at h <;> try contradiction
    next choices computed =>
      simp at h
      subst result
      obtain ⟨⟨a,msg⟩,found,accepted⟩ := List.mem_filterMap.mp mem
      simp only at accepted
      subst a
      obtain ⟨⟨e,loc⟩,whereFrom,ok⟩ := map_source _ _ _ _ computed found
      obtain ⟨eq,own,valid,choice⟩ := checked _ _ _ _ (selected _ _ _ _ _ _ ok)
      subst loc
      simp [targets] at whereFrom
      refine ⟨by simpa [controlled] using yes,own,e,?_,?_,valid,choice⟩ <;> grind

theorem no_force (cfg : Layers) (t : Tree) (s : Analysis) (result : Plan)
    (h : plan cfg t s = .ok result) (off : cfg.read .cli "force" ≠ some (.flag true)) :
    result.edits = [] := by
  cases he : result.edits with
  | nil => rfl
  | cons x xs => exact False.elim (off (declared cfg t s result h x (by simp [he])).1)

theorem age_exit (cfg : Layers) (r : Report) (res : CLI.Result) (f : Finding)
    (mem : f ∈ r.findings) (present : f.blocked.isSome = true) :
    (conclude cfg r res).exitCode = 1 := by
  have h : f.name ∈ blocked r := List.mem_map.mpr ⟨f,List.mem_filter.mpr ⟨mem,present⟩,rfl⟩
  have ne : blocked r ≠ [] := by intro eq; rw [eq] at h; contradiction
  simp [conclude,ne]

theorem unchanged_exit (cfg : Layers) (r : Report) (res : CLI.Result)
    (h : ∀ f ∈ r.findings, f.blocked = none) : conclude cfg r res = res := by
  have eq : blocked r = [] := by simpa [blocked,List.filter_eq_nil_iff] using h
  simp [conclude,eq]

end Vnpm.Audit.Repair
