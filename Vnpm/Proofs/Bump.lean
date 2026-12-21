import Vnpm.Package.Bump
import Vnpm.Proofs.Json

namespace Vnpm.Package.Bump

theorem selected_changed {current requested id : String} {tag : Option String} {result : Change}
    (h : decideVersion current requested id false tag = .selected result) :
    result.current = current ∧ some result.next ≠ SemVer.clean current := by
  simp only [decideVersion,Id.run,pure] at h
  split at h
  · simp only [Bool.not_false, Bool.true_and, beq_iff_eq] at h
    split at h
    · contradiction
    · rename_i distinct
      cases h
      exact ⟨rfl, distinct⟩
  · contradiction

theorem changed {current requested id : String} {tag : Option String} {result : Change}
    (h : choose current requested id false tag = .ok result) :
    result.current = current ∧ some result.next ≠ SemVer.clean current := by
  unfold choose at h
  split at h <;> try contradiction
  cases h
  exact selected_changed (by assumption)

theorem sets_version (pairs : Json.Fields) (next : String) :
    (fields pairs next).lookup "version" = some (.str next) :=
  Json.lookup_put _ _ _

private theorem filtered (pairs : Json.Fields) (key : String) :
    (pairs.filter (·.1 != "_id")).lookup key =
    (if key = "_id" then none else pairs.lookup key) := by
  induction pairs with
  | nil => simp
  | cons p rest ih =>
    rcases p with ⟨k, v⟩
    by_cases h : k = "_id"
    · subst k
      by_cases hkey : key = "_id"
      · subst key
        simp
        grind
      · simp [List.lookup_cons, hkey, beq_eq_false_iff_ne.mpr hkey, ih]
    · by_cases hkey : key = k
      · subst key
        simp [h]
      · simp [List.lookup_cons, beq_eq_false_iff_ne.mpr hkey, h, ih]

theorem removes_id (pairs : Json.Fields) (next : String) :
    (fields pairs next).lookup "_id" = none := by
  rw [fields, Json.lookup_put_other (by decide : "_id" ≠ "version"), filtered, ite_eq_left rfl]

theorem preserves {key : String} (pairs : Json.Fields) (next : String)
    (notVersion : key ≠ "version") (notId : key ≠ "_id") :
    (fields pairs next).lookup key = pairs.lookup key := by
  rw [fields, Json.lookup_put_other notVersion, filtered, ite_eq_right notId]

theorem lock_versions (lock pkgs root : Json.Fields) (next : String)
    (p : lock.lookup "packages" = some (.obj pkgs)) (r : pkgs.lookup "" = some (.obj root)) :
    let out := lockfile (.obj lock) next
    out.get? "version" = some (.str next) ∧
      ((out.get "packages").get "").get? "version" = some (.str next) := by
  simp [lockfile, manifest, Json.get, Json.get?, Json.fields, p, r, Json.lookup_put,
    Json.lookup_put_other (by decide : "version" ≠ "packages"), sets_version]

theorem lock_preserves_member (lock pkgs root : Json.Fields) (next : String) {key : String}
    (p : lock.lookup "packages" = some (.obj pkgs)) (r : pkgs.lookup "" = some (.obj root))
    (other : key ≠ "") :
    ((lockfile (.obj lock) next).get "packages").get? key = pkgs.lookup key := by
  simp [lockfile, manifest, Json.get, Json.get?, Json.fields, p, r, Json.lookup_put,
    Json.lookup_put_other other]

end Vnpm.Package.Bump
