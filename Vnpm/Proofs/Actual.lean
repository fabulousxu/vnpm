import Vnpm.Graph.Actual
import Vnpm.Proofs.InstallDiff
import Vnpm.Proofs.Integrity

namespace Vnpm.Graph.Actual

theorem diff_record_iff (opts : Options) (records : Json) (key : String) (info : Json) :
    (key, info) ∈ (diffRecords opts records).fields ↔
      (key, info) ∈ records.fields ∧
        ¬ ((info.text "resolved").contains '#' = true ∧ opts.gitAddress (info.text "resolved") = true) := by
  simp only [diffRecords,Json.fields,List.mem_filter,Bool.not_eq_true',← Bool.not_eq_true,
    Bool.and_eq_true]

theorem version_mismatch (root : String) (info : Json) (n : Node)
    (h₁ : n.version.isEmpty = false) (h₂ : (info.text "version").isEmpty = false)
    (neq : n.version ≠ info.text "version") : decorate root info n = n := by
  simp [decorate, consistent, h₁, h₂, neq]

theorem integrity_mismatch (root : String) (info : Json) (n : Node)
    (h₁ : n.integrity.isEmpty = false) (h₂ : (info.text "integrity").isEmpty = false)
    (neq : n.integrity ≠ info.text "integrity") : decorate root info n = n := by
  simp [decorate, consistent, h₁, h₂, neq]

theorem preserve_known (root : String) (info : Json) (n : Node) :
    let updated := decorate root info n
    updated.pkg = n.pkg ∧ updated.location = n.location ∧
      (n.integrity.isEmpty = false → updated.integrity = n.integrity) ∧
      (n.resolved.isEmpty = false → updated.resolved = n.resolved) := by
  unfold decorate
  dsimp
  split
  · simp
    exact ⟨fun h => by simp [h], fun h => by simp [h]⟩
  · simp

theorem decorate_link (root : String) (info : Json) (n : Node) (h : n.isLink = true) :
    (decorate root info n).resolved = n.resolved := by
  simp [decorate, h]
  split <;> rfl

theorem matches_archive_iff (name : String) (info pkg : Json)
    (archive : checkArchive info = true) :
    matchesArchive name info pkg = true ↔
      pkg.text "name" = info.text "name" name ∧ pkg.text "version" = info.text "version" := by
  simp [matchesArchive,archive]

theorem stale_archive (root : String) (info : Json) (n : Node)
    (archive : checkArchive info = true)
    (stale : n.packageName ≠ info.text "name" n.name ∨ n.pkg.text "version" ≠ info.text "version") :
    decorateObserved root info n true = n := by
  have mismatch : matchesArchive n.name info n.pkg ≠ true := by
    intro valid
    have pair := (matches_archive_iff _ _ _ archive).mp valid
    unfold Node.packageName at stale
    exact stale.elim (· pair.1) (· pair.2)
  simp [decorateObserved,mismatch]

/-- Even if a new alias reuses the same version, an ordinary scanned
    package must be replaced when the requested archive has a digest
    or URL and the installed manifest contradicts the lock. -/
theorem stale_archive_change (i : Install.Diff.Input) (root loc : String)
    (info : Json) (a b : Node) (child : loc ≠ "")
    (archive : checkArchive info = true)
    (stale : a.packageName ≠ info.text "name" a.name ∨ a.pkg.text "version" ≠ info.text "version")
    (noDigest : a.integrity = "") (noSource : a.resolved = "")
    (target : b.integrity ≠ "" ∨ b.resolved ≠ "") :
    Install.Diff.decideEdit i loc (some (decorateObserved root info a true)) (some b) =
      some (.change a b) := by
  rw [stale_archive root info a archive stale]
  by_cases digest : b.integrity = ""
  · apply (Install.Diff.change_iff _ _ _ _).mpr
    refine ⟨child,.inr (.inr (.inr (.inr (.inl ?_))))⟩
    have source := target.resolve_left (fun bad => bad digest)
    simp [Install.Identity.same, Install.Diff.oldIdentity, Install.Diff.newIdentity,
          noSource, noDigest, digest, Ne.symm source]
  · apply Install.Diff.different_archive i loc a b child (.inr digest)
    simp [noDigest,Integrity.parse_empty,Integrity.equivalent]

theorem observed_link_iff (opts : Options) (loc target : String) (pkg : Json) (err : Option Error) :
    (observed opts loc target pkg err).isLink = true ↔ loc ≠ target := by
  by_cases h : loc = target <;> simp [observed, Node.create, Node.isLink, h]

end Vnpm.Graph.Actual
