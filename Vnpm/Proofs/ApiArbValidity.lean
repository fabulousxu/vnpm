import Vnpm.Api.ArbValidity

namespace Vnpm.Api.ArbValidity
open Graph.Validity

theorem link_paths (install workspace link : Bool) :
    linkAction install workspace link = .str "paths" ↔
      link = true ∧ (install = false ∨ workspace = true) := by
  cases install <;> cases workspace <;> cases link <;> simp [linkAction]

theorem directory_result (install : Bool) (c : Graph.Candidate) (fetch : String) :
    directory install c fetch =
      match linkAction install c.workspace c.isLink with
      | .bool value => value
      | _ => Config.Path.absolute "/" c.realpath == fetch := by
  cases install <;> cases hw : c.workspace <;> cases hl : c.isLink <;>
    simp [directory,linkAction,hw,hl]

theorem archive_result (c : Graph.Candidate) (spec : Package.Spec.Local)
    (plain : c.isLink = false) (known : c.resolved.isEmpty = false) :
    plan (.arr [.str "file",.str c.resolved,.str spec.fetch]) =
      .ok (.bool (tarball c spec)) := by
  simp [plan,tarball,plain,known]

theorem accepts_version (version rule : String) :
    satisfiesLoose version rule = true ↔ ∃ r, SemVer.Range.parse rule true = some r ∧
      ∃ v, SemVer.parse version r.loose = some v ∧ r.test v = true := by
  simp [satisfiesLoose, SemVer.Range.satisfies, Option.any_eq_true]

theorem failed_range (version rule : String)
    (invalidRule : SemVer.Range.parse rule true = none) :
    plan (.arr [.str "version",.str version,.str rule]) = .ok (.bool false) ∧
    plan (.arr [.str "foreign",.str rule]) = .ok (.bool false) := by
  simp [plan,satisfiesLoose,foreignVersion,invalidRule]

theorem pin_iff (commit : String) :
    pinned commit = true ↔ 40 ≤ commit.length ∧ commit.length ≤ 64 ∧
      ∀ c ∈ commit.toList, c.isDigit = true ∨ "abcdefABCDEF".contains c = true := by
  simp [pinned,and_assoc]

theorem read_lock_iff (pin hasRange : Bool) :
    afterRepo pin hasRange = .arr (lockFields.map Json.str) ↔ pin = false ∧ hasRange = false := by
  cases pin <;> cases hasRange <;> simp [afterRepo]

theorem git_range_first (pin : Bool) :
    plan (.arr [.str "repo",.bool pin,.bool true]) = .ok (.str "version") := by
  rfl

theorem unchanged_ref (commit locked : String) :
    commitValid commit (some locked) = true ↔ locked = commit := by
  simp [commitValid]

theorem changed_ref (commit locked : String) (changed : locked ≠ commit) :
    plan (.arr [.str "locked",.str commit,.str locked]) = .ok (.bool false) := by
  simp [plan,commitValid,changed]

theorem tag_remote (kind : String) :
    plan (.arr [.str "tag",.str kind]) = .ok (.bool true) ↔ kind = "remote" := by
  simp [plan]

end Vnpm.Api.ArbValidity
