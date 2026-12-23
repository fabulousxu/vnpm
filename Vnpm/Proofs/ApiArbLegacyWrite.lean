import Vnpm.Api.ArbLegacyWrite
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbLegacyWrite
open ArbDecision Lockfile.Rebuild

theorem incoming_key (loc : String) :
    let xs := loc.splitOn "node_modules"
    plan (.arr [.str "rank",.str loc]) = .ok (.arr [.num xs.length,.str (xs.getLast?.getD "")]) := by
  rfl

theorem non_file (path spec : String) (h : spec.dropPrefix? "file:" = none) :
    plan (.arr [.str "requires",.str path,.str spec]) = .ok (.str spec) := by
  simp [plan,legacySpec,h]

theorem saved_exclusive (kind fromKind : String) (h : savedVersion kind = true) :
    keepLegacyAddress kind fromKind = false := by
  simp [savedVersion] at h
  rcases h with rfl | rfl <;> simp [keepLegacyAddress]

theorem git_exclusive (kind fromKind : String) (h : gitVersion kind fromKind = true) :
    keepLegacyAddress kind fromKind = false := by
  simp [gitVersion] at h
  rcases h with rfl | rfl <;> simp [keepLegacyAddress]

theorem directory_exclusive (kind fromKind : String) (h : kind = "directory" ∨ fromKind = "directory") :
    keepLegacyAddress kind fromKind = false := by
  rcases h with rfl | rfl <;> simp [keepLegacyAddress]

theorem link_first (read : String → Bool) (h : read "link" = true) :
    follow read (rules.get "version") = .str "link" ∧ version.trace read = ["link"] := by
  change follow read (version.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [version,Tree.run,Tree.trace,h]

theorem archive_before_git (read : String → Bool) (h : read "link" = false) (s : read "saved" = true) :
    follow read (rules.get "version") = .str "saved" ∧ version.trace read = ["link","saved"] := by
  change follow read (version.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [version,Tree.run,Tree.trace,h,s]

theorem aliases_not_root (read : String → Bool) (h : read "root" = true) :
    follow read (rules.get "version") ≠ .str "alias" := by
  change follow read (version.encode id Json.str) ≠ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [version,Tree.run,h]
  repeat' split
  all_goals decide

theorem extraneous_first (read : String → Bool) (extra : read "extra" = true) :
    follow read (rules.get "flags") = .str "extraneous" ∧ flags.trace read = ["extra"] := by
  change follow read (flags.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [flags,Tree.run,Tree.trace,extra]

theorem requires_decision (read : String → Bool) :
    follow read (rules.get "requires") =
      .str (if read "any" then if read "tree" then "root" else "dependencies" else "skip") := by
  change follow read (requirements.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [requirements,Tree.run]

theorem bad_source (b : Bool) (kind : String) :
    plan (.arr [.str "source",.str kind,.bool b]) = .error invalid := by rfl

end Vnpm.Api.ArbLegacyWrite
