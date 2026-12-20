import Vnpm.Graph.Query.Evaluate

namespace Vnpm.Graph.Query

theorem attr_iff (m : Matcher) (pkg : Json) :
    m.test pkg ↔ ∃ obj ∈ m.objects pkg, m.matches obj := by
  simp [Matcher.test, List.any_eq_true]

theorem existence (m : Matcher) (pkg : Json) (h : m.op = "") :
    m.test pkg ↔ ∃ obj ∈ m.objects pkg, Package.Update.truthy (obj.get m.property) := by
  simp [attr_iff, Matcher.matches, h]

theorem parent_iff (ctx : Context) (prior : Locations) (loc : String) :
    hasParent ctx prior loc ↔ ∃ n, ctx.tree.node? loc = some n ∧
        ∃ parent ∈ parents ctx n, parent ∈ prior := by
  cases h : ctx.tree.node? loc <;> simp [hasParent, h, List.any_eq_true]

theorem child_iff (ctx : Context) (prior candidates selected : List String)
    (h : combine ctx ">" prior candidates = .ok selected) (loc : String) :
    loc ∈ selected ↔ loc ∈ candidates ∧ ∃ n, ctx.tree.node? loc = some n ∧
      ∃ parent ∈ parents ctx n, ∃ prev ∈ prior, ∃ p, ctx.tree.node? prev = some p ∧ p.target = parent := by
  simp [combine, pure, Except.pure] at h
  subst selected
  simp [parent_iff, List.mem_filterMap, Option.map_eq_some_iff]

theorem sibling_excludes (ctx : Context) (prior candidates selected : List String)
    (h : combine ctx "~" prior candidates = .ok selected) (loc : String) (hl : loc ∈ selected) :
    loc ∈ candidates ∧ loc ∉ prior := by
  simp [combine, pure, Except.pure] at h
  subst selected
  simp at hl
  exact ⟨hl.1, hl.2.1⟩

theorem direct_children_empty (ctx : Context) (prior : List String) :
    combine ctx ">" prior [] = .ok [] := by
  simp [combine]
  rfl

end Vnpm.Graph.Query
