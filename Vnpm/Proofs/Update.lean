import Vnpm.Package.Update
import Vnpm.Proofs.NameOrder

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
    entry ∈ sorted fields ↔ entry ∈ fields :=
  (Collate.sortBy_perm fields Prod.fst).mem_iff

theorem dependency_mem (data : Json) (group : String) (inGroups : group ∈ depTypes)
    {p : String × Json} (inFields : p ∈ entries (data.get group)) :
    p.1 ∈ dependencyNames data :=
  List.mem_flatMap.mpr ⟨group,inGroups,List.mem_map.mpr ⟨p,inFields,rfl⟩⟩

theorem printable_group (data : Json) (group : String) (inGroups : group ∈ depTypes)
    (localNames : NameOrder.printable (dependencyNames data)) :
    NameOrder.sortBy? none (entries (data.get group)) Prod.fst =
      some (sorted (entries (data.get group))) := by
  exact (NameOrder.local_iff ..).mpr ⟨fun _ mem =>
    (NameOrder.printable_iff _).mp localNames _ (dependency_mem data group inGroups mem),rfl⟩

theorem covered_group (data : Json) (group : String) (inGroups : group ∈ depTypes)
    {reply : Json} {table : NameOrder.Table}
    (ok : NameOrder.table? (dependencyNames data).eraseDups reply = some table) :
    ∃ result, NameOrder.sortBy? (some table) (entries (data.get group)) Prod.fst = some result ∧
      result.Perm (entries (data.get group)) := by
  have ready := (NameOrder.covered table Prod.fst (entries (data.get group))).mpr
    (fun p hp => ((NameOrder.table_valid ok).1 p.1).mpr
      (List.mem_eraseDups.mpr (dependency_mem data group inGroups hp)))
  obtain ⟨ys,h⟩ := Option.isSome_iff_exists.mp ready
  exact ⟨ys,h,NameOrder.perm _ _ _ _ h⟩

theorem workspace_slots (draft : Query.Draft) (xs : List (Option Query.Draft))
    (array : draft.get? "workspaces" = some (.arr xs)) :
    validateWorkspaceDraft draft = .ok () ↔
      xs ≠ [] ∧ ∀ v, some v ∈ xs → v.json.string?.isSome = true := by
  rw [validateWorkspaceDraft, array]
  simp [List.isEmpty_iff, Option.all]
  intro _
  constructor
  · exact fun valid v hv => valid (some v) hv
  · rintro valid (_ | v) hv
    · rfl
    · exact valid v hv

theorem normalized_valid {data : Query.Draft} {result : Json} {order : Option NameOrder.Table}
    (h : normalize data order = .ok result) :
    validateScripts ((fieldsForUpdate data).get "scripts") = .ok () ∧
    validateWorkspaceDraft data = .ok () := by
  cases hs : validateScripts ((fieldsForUpdate data).get "scripts") with
  | error err => simp [normalize, hs, Bind.bind, Except.bind] at h
  | ok u =>
    cases hw : validateWorkspaceDraft data with
    | error err => simp [normalize, hs, hw, Bind.bind, Except.bind] at h
    | ok w => exact ⟨rfl, rfl⟩

theorem plan_saved {doc : Document} {op : Operation} {args : List String} {contents : String}
    {order : Option NameOrder.Table} (h : plan doc op args order = .ok (some contents)) :
    args ≠ [] ∧ ∃ data updated,
      args.foldlM (fun j a => change j op a) (.packed doc.content) = .ok data ∧
      normalize data order = .ok updated ∧ doc.write? updated = some contents := by
  unfold plan prepare at h
  split at h
  · contradiction
  · rename_i nonempty
    refine ⟨by simpa [List.isEmpty_iff] using nonempty, ?_⟩
    unfold finish at h
    split at h
    · contradiction
    · rename_i data edits
      cases norm : normalize data order with
      | error err => rw [norm] at h; contradiction
      | ok updated =>
        rw [norm] at h
        exact ⟨data, updated, edits, norm, Except.ok.inj h⟩

/-- The command obtains ranks between preparation and finishing. The
    bounds and validity checks still precede every proposed write. -/
theorem finish_checked {doc : Document} {op : Operation} {args : List String} {contents : String}
    {order : Option NameOrder.Table}
    (saved : finish doc order (prepare doc op args) = .ok (some contents)) :
    args ≠ [] ∧ ∃ data updated,
      args.foldlM (fun j a => change j op a) (.packed doc.content) = .ok data ∧
      validateScripts ((fieldsForUpdate data).get "scripts") = .ok () ∧
      validateWorkspaceDraft data = .ok () ∧
      normalize data order = .ok updated ∧
      contents = (layout doc.raw).render updated ∧ comparable doc.raw ≠ comparable contents := by
  obtain ⟨ne,data,updated,edits,norm,write⟩ := plan_saved (doc := doc) (op := op)
    (args := args) (order := order) saved
  have valid := normalized_valid norm
  exact ⟨ne,data,updated,edits,valid.1,valid.2,norm,write_changed write⟩

end Update
end Vnpm.Package
