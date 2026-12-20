import Vnpm.Package.Update

namespace Vnpm.Package

theorem write_changed {doc : Document} {updated : Json} {contents : String}
    (h : doc.write? updated = some contents) :
    contents = (layout doc.raw).render updated ∧ comparable doc.raw ≠ comparable contents := by
  simp only [Document.write?] at h
  split at h
  · contradiction
  · rename_i ne
    injection h with eq
    subst contents
    exact ⟨rfl, fun e => ne (beq_iff_eq.mpr e)⟩

theorem write_unchanged {doc : Document} {updated : Json}
    (h : comparable doc.raw = comparable ((layout doc.raw).render updated)) :
    doc.write? updated = none := by
  simp [Document.write?, h]

namespace Update

theorem sorted_fields (fields : Json.Fields) (entry : String × Json) :
    entry ∈ sorted fields ↔ entry ∈ fields := List.mem_mergeSort

theorem normalized_valid {data result : Json} (h : normalize data = .ok result) :
    validateScripts (data.get "scripts") = .ok () ∧
    validateWorkspaces (data.get "workspaces") = .ok () := by
  cases hs : validateScripts (data.get "scripts") with
  | error err => simp [normalize, hs, Bind.bind, Except.bind] at h
  | ok u =>
    cases hw : validateWorkspaces (data.get "workspaces") with
    | error err => simp [normalize, hs, hw, Bind.bind, Except.bind] at h
    | ok w => exact ⟨rfl, rfl⟩

theorem plan_saved {doc : Document} {op : Operation} {args : List String} {contents : String}
    (h : plan doc op args = .ok (some contents)) :
    args ≠ [] ∧ ∃ data updated,
      args.foldlM (fun j a => change j op a) doc.content = .ok data ∧
      normalize data = .ok updated ∧ doc.write? updated = some contents := by
  unfold plan at h
  split at h
  · contradiction
  · rename_i nonempty
    refine ⟨by simpa [List.isEmpty_iff] using nonempty, ?_⟩
    split at h
    · contradiction
    · rename_i data edits
      cases norm : normalize data with
      | error err => rw [norm] at h; contradiction
      | ok updated =>
        rw [norm] at h
        exact ⟨data, updated, edits, norm, Except.ok.inj h⟩

end Update
end Vnpm.Package
