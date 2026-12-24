import Vnpm.Config.WorkspaceSelection

namespace Vnpm.Workspaces.Selection

theorem matching_iff (s : Selection) (members : List Member) (m : Member) :
    m ∈ s.matching members ↔ m ∈ members ∧
      (s.filters = [] ∨ ∃ f ∈ s.filters, s.accepts f m = true) := by
  unfold matching
  split
  · rename_i h
    simp [List.isEmpty_iff.mp h]
  · rename_i h
    simp [List.isEmpty_iff] at h
    simp [h, List.mem_flatMap]
    grind

theorem select_nonempty {s : Selection} {name : Key} {members result : List Member}
    (h : s.select name members = .ok result) : result ≠ [] := by
  simp only [select] at h
  split at h
  · contradiction
  · rename_i nonempty
    cases h
    simpa [List.isEmpty_iff] using nonempty

theorem no_root_sound {s : Selection} {name : Key} {members result : List Member}
    (disabled : s.includeRoot = false) (h : s.select name members = .ok result) :
    ∀ m ∈ result, m ∈ members := by
  simp only [select] at h
  split at h
  · contradiction
  · cases h
    simp only [apply, disabled, Bool.false_eq_true, ↓reduceIte]
    exact fun m hm => ((matching_iff s members m).mp hm).1

theorem accepts_iff (s : Selection) (f : String) (m : Member) :
    s.accepts f m ↔ Key.text f = m.name ∨ Config.Path.absolute s.relativeFrom f = m.path ∨
      parentRule (Config.Path.relative s.root (Config.Path.absolute s.cwd f)) (s.relativeName f m) ∨
      parentRule f (s.relativeName f m) := by
  simp [accepts, or_assoc]

theorem named_selection {s : Selection} {members : List Member} {m : Member}
    {f : String} (member : m ∈ members) (requested : f ∈ s.filters) (name : m.name = .text f) :
    m ∈ s.matching members := by
  exact (matching_iff ..).mpr ⟨member, .inr ⟨f,requested,(accepts_iff ..).mpr (.inl name.symm)⟩⟩

theorem resolved_selection {s : Selection} {members : List Member} {m : Member} {f : String}
    (member : m ∈ members) (requested : f ∈ s.filters)
    (resolved : Config.Path.absolute s.relativeFrom f = m.path) :
    m ∈ s.matching members := by
  exact (matching_iff ..).mpr ⟨member,
    .inr ⟨f,requested,(accepts_iff ..).mpr (.inr (.inl resolved))⟩⟩

theorem parent_selection {s : Selection} {members : List Member} {m : Member} {f : String}
    (member : m ∈ members) (requested : f ∈ s.filters)
    (parent : Pattern.test (f.replace "\\" "/" ++ "/*") (s.relativeName f m)) :
    m ∈ s.matching members := by
  exact (matching_iff ..).mpr ⟨member,
    .inr ⟨f,requested,(accepts_iff ..).mpr (.inr (.inr (.inr parent)))⟩⟩

theorem error_iff (s : Selection) (members : List Member) (name : Key) (msg : String) :
    s.select name members = .error msg ↔ s.includeRoot = false ∧ msg = s.error ∧
      ∀ m ∈ members, s.filters ≠ [] ∧ ∀ f ∈ s.filters, s.accepts f m = false := by
  have empty : s.matching members = [] ↔
      ∀ m ∈ members, s.filters ≠ [] ∧ ∀ f ∈ s.filters, s.accepts f m = false := by
    rw [List.eq_nil_iff_forall_not_mem]
    simp [matching_iff]
  rw [← empty]
  cases root : s.includeRoot <;> simp [select, apply, root, List.isEmpty_iff] <;> grind

theorem include_root_head (s : Selection) (name : Key) (members : List Member)
    (enabled : s.includeRoot) :
    ∃ first more, s.select name members = .ok (first :: more) ∧ first.name = name ∧
      ∀ m ∈ more, m.name ≠ name := by
  let chosen := s.matching members
  have head : ((chosen.find? (·.name == name)).getD ⟨name,s.root⟩).name = name := by
    cases h : chosen.find? (·.name == name) with
    | none => rfl
    | some m =>
      have same := List.find?_some h
      simpa using same
  refine ⟨_,chosen.filter (·.name != name),?_,head,?_⟩
  · simp [select, apply, enabled, chosen]
  · simp

end Vnpm.Workspaces.Selection
