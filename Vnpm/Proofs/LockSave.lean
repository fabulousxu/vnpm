import Vnpm.Lockfile.Serialize
import Vnpm.Proofs.Object

namespace Vnpm.Lockfile

theorem patch_upgrade {s : State} (ordinary : s.options.hidden = false)
    (old : below s.version 4) (reason : patched s ∨ extended s) :
    outputVersion s = .num 4 := by
  simp [outputVersion, needsUpgrade, ordinary, old, reason]

theorem version_written (s : State) : (commit s).get? "lockfileVersion" = some (outputVersion s) := by
  unfold commit project
  simp only
  split
  · simp (disch := decide) [Json.get_erase_other, Json.get_set_other, Json.get_set]
  · split
    · simp (disch := decide) [Json.get_erase_other, Json.get_set]
    · split
      · simp (disch := decide) [Json.get_erase_other, Json.get_set]
      · exact Json.get_set _ _ _

theorem hidden_fields {s : State} (hidden : s.options.hidden) :
    outputVersion s = .num 3 ∧ (commit s).get? "dependencies" = none ∧
      ((commit s).get "packages").get? "" = none := by
  simp (disch := decide) [commit, project, outputVersion, hidden, Json.get, Json.get_erase,
    Json.get_erase_other, Json.get_set]

theorem modern_fields (data version : Json) (modern : below version 3 = false) :
    (project data version false).get? "dependencies" = none ∧
    (project data version false).get? "packages" = data.get? "packages" := by
  simp (disch := decide) [project, modern, Json.get_erase, Json.get_erase_other, Json.get_set_other]

theorem legacy_fields (data : Json) :
    (project data (.num 1) false).get? "packages" = none ∧
    (project data (.num 1) false).get? "dependencies" = data.get? "dependencies" := by
  have old : below (.num 1) 2 = true := by decide
  have before : below (.num 1) 3 = true := by decide
  simp (disch := decide) [project, old, before, Json.get_erase, Json.get_erase_other, Json.get_set_other]

theorem dual_fields (data : Json) :
    (project data (.num 2) false).get? "packages" = data.get? "packages" ∧
    (project data (.num 2) false).get? "dependencies" = data.get? "dependencies" := by
  change ((data.set "lockfileVersion" (.num 2)).get? "packages" = _) ∧
    ((data.set "lockfileVersion" (.num 2)).get? "dependencies" = _)
  constructor <;> apply Json.get_set_other <;> decide

end Vnpm.Lockfile
