import Vnpm.Api.ArbWorkspaceDisk

namespace Vnpm.Api.ArbWorkspaceDisk

theorem folder_suffix (raw : String) :
    (asFolder raw).endsWith "/" = true := by
  simp only [asFolder]
  split
  · assumption
  · rw [String.endsWith,String.Slice.endsWith_string_iff]
    simp

theorem paths (xs : List String) :
    (xs.map Json.str).mapM Json.string? = some xs := by
  induction xs with
  | nil => rfl
  | cons a xs ih => simp [List.mapM_cons,Json.string?,ih]

theorem folder_order (xs : List String) :
    plan (.arr [.str "folders",.arr (xs.map Json.str)]) =
      .ok (.arr ((xs.map asFolder).map Json.str)) := by
  simp only [plan,paths]
  rfl

theorem distinct_paths (name first : String) (more : List String) :
    decode (.arr [.str name,.arr ((first :: more).map Json.str)]) =
      some (name,(first :: more).eraseDups) := by
  simp only [decode,paths]
  rfl

theorem same_path (name path : String) :
    decode (.arr [.str name,.arr [.str path,.str path]]) = some (name,[path]) := by
  have h := distinct_paths name path [path]
  simpa [List.eraseDups,List.eraseDupsBy,List.eraseDupsBy.loop] using h

theorem missing_path (name : String) :
    decode (.arr [.str name,.arr []]) = none := by rfl

theorem success_iff (groups : List Group) (paths : List String) :
    validate groups = .ok paths ↔
      (∀ g ∈ groups, g.2.length ≤ 1) ∧ paths = groups.map (fun p => p.2.headD "") := by
  unfold validate
  split <;> simp_all [bind,Except.bind,pure,Except.pure,throw] <;> grind

theorem duplicate_iff (groups : List Group) (e : Error) :
    validate groups = .error e ↔ (∃ g ∈ groups, g.2.length > 1) ∧
      e = {code := "EDUPLICATEWORKSPACE",message := Workspaces.conflictGroups groups} := by
  unfold validate
  split <;> simp_all [bind,Except.bind,pure,Except.pure,throw]
  · let err : Error := {code := "EDUPLICATEWORKSPACE",message := Workspaces.conflictGroups groups}
    change (Except.error err : Except Error (List String)) = .error e ↔ e = err
    simp [eq_comm]
  · grind

theorem preserve_size (groups : List Group) (rows : List String) (h : validate groups = .ok rows) :
    rows.length = groups.length := by
  rw [((success_iff _ _).mp h).2,List.length_map]

theorem empty_group_rejected (name : String) (more : List Json) :
    plan (.arr [.str "validate",.arr (.arr [.str name,.arr []] :: more)]) = .error invalid := by
  rfl

end Vnpm.Api.ArbWorkspaceDisk
