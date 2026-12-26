import Vnpm.Audit.Bulk

namespace Vnpm.Audit.Bulk

open Config Graph Registry Http

theorem distinct_member (seen : Locations) (items : List String) (name : String) :
    name ∈ distinct seen items ↔ name ∈ items ∧ name ∉ seen := by
  induction items generalizing seen with
  | nil => simp [distinct]
  | cons x xs ih =>
    by_cases h : x ∈ seen
    · have a := Std.HashSet.contains_iff_mem.mpr h
      simp only [distinct,a,ite_true,List.mem_cons,ih]
      grind
    · have a : seen.contains x = false := by simpa using h
      simp only [distinct,a,Bool.false_eq_true,ite_false,List.mem_cons,ih,Std.HashSet.mem_insert,beq_iff_eq]
      grind

theorem unique (seen : Locations) (items : List String) : (distinct seen items).Nodup := by
  induction items generalizing seen with
  | nil => simp [distinct]
  | cons x xs ih =>
    simp only [distinct]
    split
    · exact ih _
    · exact List.nodup_cons.mpr ⟨by simp [distinct_member],ih _⟩

theorem indexed (name : String) (items : List Node) :
    ((items.foldr add ({} : Groups))[name]?).getD [] = items.filter (·.packageName == name) := by
  induction items with
  | nil => simp
  | cons x xs ih =>
    by_cases h : x.packageName = name
    · simp [add,h,ih]
    · simp [add,h,Std.HashMap.getElem?_insert,ih]

theorem version_member (s : Scope) (name version : String) :
    version ∈ versions (index s) name ↔
    ∃ n ∈ s.tree.all, s.accepts n = true ∧ n.packageName = name ∧ n.version = version := by
  simp [versions,distinct_member,index,indexed,and_assoc,and_left_comm,and_comm]

theorem no_duplicate (s : Scope) (name : String) : (versions (index s) name).Nodup :=
  unique ..

theorem included (s : Scope) (name version : String) :
    (∃ values, (name,Json.arr values) ∈ fields s (index s) ∧ Json.str version ∈ values) ↔
    ∃ n ∈ s.tree.all, s.accepts n = true ∧ n.packageName = name ∧ n.version = version := by
  rw [← version_member]
  constructor
  · rintro ⟨values,field,item⟩
    obtain ⟨k,_,eq⟩ := List.mem_filterMap.mp field
    dsimp only at eq
    split at eq <;> try contradiction
    cases eq
    simpa using item
  · intro h
    have := (version_member s name version).mp h
    obtain ⟨n,known,_,rfl,_⟩ := this
    refine ⟨(versions (index s) n.packageName).map Json.str,List.mem_filterMap.mpr ⟨n.packageName,?_,?_⟩,?_⟩
    · exact (distinct_member ..).mpr ⟨List.mem_append.mpr (.inr (List.mem_map.mpr ⟨n,known,rfl⟩)),by simp⟩
    · dsimp only
      split
      · rename_i eq
        simp at eq
        rw [eq] at h
        contradiction
      · rfl
    · exact List.mem_map.mpr ⟨_,h,rfl⟩

theorem prior_names_preserve_versions (s : Scope) (prior : List String) (name version : String) :
    let reordered := {s with priorNames := prior}
    (∃ values, (name,Json.arr values) ∈ fields reordered (index reordered) ∧ Json.str version ∈ values) ↔
    (∃ values, (name,Json.arr values) ∈ fields s (index s) ∧ Json.str version ∈ values) := by
  dsimp only
  rw [included, included]
  rfl

/-- Even an earlier package name cannot produce an empty or stale key. -/
theorem field_has_live_node (s : Scope) (name : String) (value : Json)
    (kept : (name,value) ∈ fields s (index s)) :
    ∃ n ∈ s.tree.all, s.accepts n = true ∧ n.packageName = name := by
  obtain ⟨key,_,found⟩ := List.mem_filterMap.mp kept
  dsimp only at found
  split at found <;> try contradiction
  cases found
  rename_i nonempty
  cases h : versions (index s) name with
  | nil => simp [h] at nonempty
  | cons version _ =>
    obtain ⟨n,mem,eligible,named,_⟩ := (version_member s name version).mp (by simp [h])
    exact ⟨n,mem,eligible,named⟩

theorem allowed (s : Scope) (n : Node) (h : s.accepts n = true) :
    n.version ≠ "" ∧ ¬n.isRoot ∧ ¬n.isLink ∧ n.location ∉ s.links ∧
      (s.allowed.isEmpty = true ∨ n.location ∈ s.allowed) ∧
      Resolver.shouldOmit s.tree n s.omitted = false := by
  simpa [Scope.accepts,and_assoc] using h

theorem excludes_target {tree : Tree} {members : List String} {cfg : Layers} {s : Scope}
    (built : scope tree members cfg = .ok s) (link n : Node) (known : link ∈ tree.all)
    (points : link.link = some n.location) : s.accepts n = false := by
  have target : n.location ∈ Std.HashSet.ofList (tree.all.filterMap (·.link)) := by
    rw [Std.HashSet.mem_ofList,List.contains_iff_mem,List.mem_filterMap]
    exact ⟨link,known,points⟩
  unfold scope at built
  generalize filterSet tree members cfg = a at built
  cases a <;> cases built
  simp only [Scope.accepts,Std.HashSet.contains_iff_mem.mpr target,Bool.not_true,Bool.and_false,
    Bool.false_and]

variable {m : Type → Type} [Monad m] {α : Type} (enabled offline : Bool)
    (base : String) (s : Scope) (send : Request → ByteArray → m α)

theorem no_request (skip : enabled = false ∨ offline = true ∨ s.tree.nodes.size ≤ 1) :
    query enabled offline base s send = pure none := by
  rcases skip with h|h|h <;> simp [query,h]

theorem no_inventory (empty : (payload s).fields = []) :
    query enabled offline base s send = pure none := by
  simp [query,empty]

theorem sent (large : s.tree.nodes.size > 1) (available : (payload s).fields ≠ []) :
    query true false base s send =
      (do let answer ← send (request base) (payload s).render.toUTF8; pure (some answer)) := by
  simp [query,available,Nat.not_le_of_gt large]

end Vnpm.Audit.Bulk
