import Vnpm.Package.Document

namespace Vnpm.Package

theorem decode_source {path raw : String} {file : Document}
    (h : decode path raw = .ok file) :
    file.path = path ∧ file.raw = raw ∧ ManifestJson.parseFile raw = .ok file.content := by
  unfold decode at h
  split at h
  · contradiction
  · cases h
    exact ⟨rfl, rfl, by assumption⟩

theorem decode_rejects {path raw reason : String} (h : ManifestJson.parseFile raw = .error reason) :
    ∀ file, decode path raw ≠ .ok file := by
  simp [decode, h]

end Vnpm.Package
