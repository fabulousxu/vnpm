import Vnpm.Registry.DistTag
import Vnpm.Commands.DistTag

namespace Vnpm.Registry.DistTag

/-- A redirect or response body cannot select the displayed URL or
    alter the cache diagnostic. -/
theorem response_private (base name url : String) (r s : Http.Response) (elapsed : Nat)
    (state : FetchLog.CacheState) (status : r.status = s.status) (attempts : r.attempts = s.attempts) :
    DistTagCommand.httpEvent base name url r elapsed state =
      DistTagCommand.httpEvent base name url s elapsed state := by
  simp [DistTagCommand.httpEvent,FetchLog.line,status,attempts]

theorem group_only (c : Command) (ok : members c = true) :
    c.action = .list ∧ (c.package = "" ∨ c.package = "." ∨ c.package.startsWith ".@" = true) := by
  simpa [members, String.isEmpty_iff,or_assoc] using ok

theorem extracted {name : String} {data : Json} {tags : Json.Fields}
    (ok : extract name data = .ok tags) :
    tags ≠ [] ∧ ∀ p, p ∈ tags ↔ p ∈ Package.Update.entries data ∧ p.1 ≠ "_etag" := by
  unfold extract at ok
  dsimp at ok
  split at ok
  · contradiction
  · cases ok
    simp_all [List.isEmpty_iff]

theorem all_lines (tags : Json.Fields) :
    (lines tags).Perm (tags.map fun e => e.1 ++ ": " ++ Inspect.asString e.2) :=
  List.mergeSort_perm ..

theorem no_range {raw result : String} (ok : checkTag raw = .ok result) :
    result = SemVer.trim raw ∧ SemVer.Range.parse result = none := by
  unfold checkTag at ok
  dsimp at ok
  split at ok
  · contradiction
  · cases ok
    simp_all

theorem unchanged (tags : Json.Fields) (tag v : String) :
    add tags tag v = none ↔ tags.lookup tag = some (.str v) := by
  cases eq : tags.lookup tag with
  | none => simp [add,eq]
  | some j => cases j <;> simp [add,eq,Json.string?]

theorem adding {tags : Json.Fields} {tag v : String} {edit : Edit}
    (ok : add tags tag v = some edit) :
    tags.lookup tag ≠ some (.str v) ∧ edit.change.method = .put ∧
      edit.change.data = some (Json.str v).render.toUTF8 := by
  have diff : tags.lookup tag ≠ some (.str v) := by
    intro same
    rw [(unchanged ..).mpr same] at ok
    contradiction
  unfold add at ok
  split at ok
  · contradiction
  · cases ok
    exact ⟨diff,rfl,rfl⟩

theorem missing (tags : Json.Fields) (name tag : String) (absent : tags.lookup tag = none) :
    (remove tags name tag).isOk = false := by
  simp [remove,absent,Package.Update.truthy,Except.isOk,Except.toBool]

theorem removing {tags : Json.Fields} {name tag : String} {edit : Edit}
    (ok : remove tags name tag = .ok edit) :
    ∃ old, tags.lookup tag = some old ∧ Package.Update.truthy old = true ∧
      edit = .delete (Inspect.asString old) ∧ edit.change.method = .delete ∧
      edit.change.data = none := by
  cases eq : tags.lookup tag with
  | none =>
    have h := missing tags name tag eq
    rw [ok] at h
    contradiction
  | some old =>
    simp [remove,eq] at ok
    split at ok
    · cases ok
      exact ⟨old,rfl,by assumption,rfl,rfl,rfl⟩
    · contradiction

theorem component_checked {root tag target : String} (ok : writePath root tag = .ok target) :
    tag ≠ "" ∧ tag ≠ "." ∧ tag ≠ ".." ∧ target = root ++ "/" ++ component tag := by
  unfold writePath at ok
  split at ok
  · contradiction
  · cases ok
    simp_all [String.isEmpty_iff]

end Vnpm.Registry.DistTag
