import Vnpm.Api.ArbChanges
import Vnpm.Proofs.Transform

namespace Vnpm.Api.ArbChanges
open Package Extensions

theorem affected_names (data : Json) (name : String) :
    name ∈ changed data ↔ name ∈ data.fields.map Prod.fst ∧ (data.get name == .bool true) = false := by
  simp only [changed,Transform.differences,List.mem_mergeSort,List.mem_filter,
    List.mem_eraseDups,Bool.not_eq_true']

theorem sorted_names (data : Json) :
    (changed data).Pairwise fun x y => Utf16.units x ≤ Utf16.units y := by
  unfold changed Transform.differences
  apply List.Pairwise.imp _ (List.pairwise_mergeSort _ _ _)
  · intro x y h
    exact of_decide_eq_true h
  · simp only [decide_eq_true_eq]
    exact fun _ _ _ => List.le_trans
  · simp only [Bool.or_eq_true,decide_eq_true_eq]
    exact fun _ _ => List.le_total _ _

theorem output_fields (data : Json) (field : String) (value : Json) :
    (field,value) ∈ delta data ↔
      field ∈ fields ∧ changed (data.get field) ≠ [] ∧
      value = .arr ((changed (data.get field)).map Json.str) := by
  unfold delta Transform.summary
  rw [List.mem_filterMap]
  constructor
  · rintro ⟨key,member,ok⟩
    simp only at ok
    split at ok
    · contradiction
    · rename_i nonempty
      simp at ok
      obtain ⟨rfl,rfl⟩ := ok
      exact ⟨member,by simpa using nonempty,rfl⟩
  · rintro ⟨member,nonempty,rfl⟩
    exact ⟨field,member,by simp [nonempty]⟩

theorem size_bound (data : Json) : (delta data).length ≤ fields.length :=
  List.length_filterMap_le _ _

theorem no_changes (data : Json) :
    provenance data = .null ↔ delta data = [] := by
  unfold provenance
  split <;> simp_all

theorem recorded (data out : Json) (ok : provenance data = out) (has : out ≠ .null) :
    out = .obj (("extensionPoint", .str Transform.point) :: delta data) ∧
    ∃ key ∈ fields, ∃ name, name ∈ changed (data.get key) := by
  have active : delta data ≠ [] := fun e => has (ok.symm.trans ((no_changes data).mpr e))
  constructor
  · rw [← ok]
    simp [provenance,active]
  · cases h : delta data with
    | nil => contradiction
    | cons p tail =>
      obtain ⟨key,value⟩ := p
      obtain ⟨member,nonempty,_⟩ := (output_fields data key value).mp (by simp [h])
      refine ⟨key,member,?_⟩
      cases hx : changed (data.get key) with
      | nil => contradiction
      | cons n rest => exact ⟨n,by simp⟩

theorem identity_parts (resolved name version : String) :
    identity resolved name version = resolved ++ ":" ++ name ++ "@" ++ version := by
  have part (s : String) :
      (if Update.truthy (.str s) then Inspect.asString (.str s) else "") = s := by
    by_cases h : s = ""
    · subst s
      rfl
    · simp [Update.truthy,Inspect.asString]
      split <;> simp_all
  let text := fun s => if Update.truthy (.str s) then Inspect.asString (.str s) else ""
  change text resolved ++ ":" ++ text name ++ "@" ++ text version = _
  simp only [text, part]

theorem protocol (data output : Json) (ok : plan (.arr [.str "changes",data]) = .ok output) :
    valid data = true ∧ output = provenance data := by
  simp only [plan] at ok
  split at ok <;> simp_all

end Vnpm.Api.ArbChanges
