import Vnpm.Graph.Actual

namespace Vnpm.Graph.Actual

theorem diff_record_iff (opts : Options) (records : Json) (key : String) (info : Json) :
    (key, info) ∈ (diffRecords opts records).fields ↔
      (key, info) ∈ records.fields ∧
        ¬ ((info.text "resolved").contains '#' = true ∧ opts.gitAddress (info.text "resolved") = true) := by
  simp only [diffRecords,Json.fields,List.mem_filter,Bool.not_eq_true',← Bool.not_eq_true,
    Bool.and_eq_true]

theorem version_mismatch (root : String) (info : Json) (n : Node)
    (h₁ : n.version.isEmpty = false) (h₂ : (info.text "version").isEmpty = false)
    (neq : n.version ≠ info.text "version") : decorate root info n = n := by
  simp [decorate, consistent, h₁, h₂, neq]

theorem integrity_mismatch (root : String) (info : Json) (n : Node)
    (h₁ : n.integrity.isEmpty = false) (h₂ : (info.text "integrity").isEmpty = false)
    (neq : n.integrity ≠ info.text "integrity") : decorate root info n = n := by
  simp [decorate, consistent, h₁, h₂, neq]

theorem preserve_known (root : String) (info : Json) (n : Node) :
    let updated := decorate root info n
    updated.pkg = n.pkg ∧ updated.location = n.location ∧
      (n.integrity.isEmpty = false → updated.integrity = n.integrity) ∧
      (n.resolved.isEmpty = false → updated.resolved = n.resolved) := by
  unfold decorate
  dsimp
  split
  · simp
    exact ⟨fun h => by simp [h], fun h => by simp [h]⟩
  · simp

theorem decorate_link (root : String) (info : Json) (n : Node) (h : n.isLink = true) :
    (decorate root info n).resolved = n.resolved := by
  simp [decorate, h]
  split <;> rfl

theorem observed_link_iff (opts : Options) (loc target : String) (pkg : Json) (err : Option Error) :
    (observed opts loc target pkg err).isLink = true ↔ loc ≠ target := by
  by_cases h : loc = target <;> simp [observed, Node.create, Node.isLink, h]

end Vnpm.Graph.Actual
