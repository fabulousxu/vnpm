import Vnpm.Registry.View

namespace Vnpm.Registry.View

theorem selected_iff (data : Json) (wanted version : String) (manifest : Json) :
    (version, manifest) ∈ select data wanted ↔
      (version, manifest) ∈ data.fields ∧
        ∃ r, SemVer.Range.parse wanted true = some r ∧ r.satisfies version = true := by
  simp [select, Option.any_eq_true]

theorem versions_iff (data : Json) (raw : String) :
    raw ∈ versions data ↔ (∃ m, (raw, m) ∈ data.fields) ∧ (SemVer.parse raw).isSome := by
  simp [versions, List.mem_mergeSort, Option.isSome_iff_exists]

theorem unpublished (doc : Json) (raw tag : String) (readme : Bool)
    (h : Package.Update.truthy ((doc.get "time").get "unpublished") = true) :
    prepare doc raw tag readme = .error ⟨"Unpublished on " ++
      ((doc.get "time").get "unpublished").text "time" "undefined", doc.text "_id" "undefined"⟩ := by
  simp [prepare, h]
  rfl

theorem single_array (v k : String) (xs : List Json) :
    jsonResult [(v, [(k, some (.arr xs))])] = some (.arr xs) := by
  simp [jsonResult]

theorem no_results (rows : Rows) : jsonResult rows = none ↔ rows = [] := by
  cases rows with
  | nil => simp [jsonResult]
  | cons row tail =>
    rcases row with ⟨v, fields⟩
    unfold jsonResult
    split <;> simp <;> split <;> simp

end Vnpm.Registry.View
