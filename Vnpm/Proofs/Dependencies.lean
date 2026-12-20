import Vnpm.Package.Dependencies
import Vnpm.Proofs.Object

namespace Vnpm.Package.Dependencies

theorem drop_absent (pkg : Json) (field name : String) :
    ((dropEntry pkg field name).get field).get? name = none := by
  unfold dropEntry
  dsimp only
  split
  · simpa using (by assumption : ((pkg.get field).get? name).isNone = true)
  split
  · simp [Json.get, Json.get_erase]
    rfl
  · simp [Json.get, Json.get_set, Json.get_erase]

theorem drop_other (pkg : Json) (field name other : String) (h : other ≠ field) :
    (dropEntry pkg field name).get? other = pkg.get? other := by
  unfold dropEntry
  dsimp only
  split
  · rfl
  split
  · exact Json.get_erase_other h pkg
  · exact Json.get_set_other h pkg _

theorem delete_absent (pkg : Json) (k : SaveType) (name : String) :
    ((delete pkg k name).get k.field).get? name = none := by
  have other : k.field ≠ "peerDependenciesMeta" := by cases k <;> decide
  unfold delete
  split
  · unfold Json.get
    rw [drop_other _ _ _ _ other]
    exact drop_absent pkg k.field name
  · exact drop_absent pkg k.field name

theorem set_exact (pkg : Json) (k : SaveType) (name : String) (value : Json) :
    ((set pkg k name value).get k.field).get? name = some value := by
  simp [set, Json.get, Json.get_set]

theorem wildcard_preserves (pkg : Json) (k : SaveType) (name : String) (v : Json)
    (existing : (pkg.get k.field).get? name = some v) : specFor pkg k name "*" = v := by
  simp [specFor, Json.get, Json.get?] at existing ⊢
  simp [existing]

theorem dev_priority (pkg : Json) (name : String) (dev : present pkg .dev name = true) :
    infer pkg name = .dev := by simp [infer, dev]

theorem retain_bounded (save version raw : String) (req proposal : SemVer.Range)
    (bounded : raw ≠ "*") (a : SemVer.Range.parse raw true = some req)
    (b : SemVer.Range.parse (preferred save version) true = some proposal)
    (wider : proposal.subset req = false) : savedRange save version raw true = raw := by
  simp [savedRange, bounded, a, b, wider]

end Vnpm.Package.Dependencies
