import Vnpm.Runtime.Digest

namespace Vnpm.Integrity

theorem match_iff (expected : List Hash) (actual : Hash) :
    matchesDigest expected actual ↔ strongest expected = some actual.alg ∧
      ∃ h ∈ expected, h.alg = actual.alg ∧ h.digest = actual.digest := by
  simp [matchesDigest, List.any_eq_true]

theorem verified_evidence (v : Verified) :
    strongest v.expected = some v.measured.alg ∧
      ∃ h ∈ v.expected, h.alg = v.measured.alg ∧ h.digest = v.measured.digest :=
  (match_iff _ _).mp v.accepted

theorem accept_inputs (expected : List Hash) (data : ByteArray) (actual : Hash)
    (size : Option Nat) (v : Verified) (h : accept expected data actual size = .ok v) :
    v.data = data ∧ v.measured = actual ∧ v.expected = expected := by
  unfold accept at h
  split at h
  · cases h
  split at h
  · cases h
    exact ⟨rfl, rfl, rfl⟩
  · cases h

theorem accept_iff (expected : List Hash) (data : ByteArray) (actual : Hash) (size : Option Nat) :
    (∃ v, accept expected data actual size = .ok v) ↔
      strongest expected = some actual.alg ∧
      ∃ h ∈ expected, h.alg = actual.alg ∧ h.digest = actual.digest := by
  constructor
  · rintro ⟨v, h⟩
    obtain ⟨_, ha, he⟩ := accept_inputs _ _ _ _ _ h
    rw [← ha, ← he]
    exact verified_evidence v
  · intro ok
    have match' := (match_iff _ _).mpr ok
    simp [accept, ok.1, match']

theorem mismatch_blocks (expected : List Hash) (data : ByteArray) (actual : Hash)
    (size : Option Nat)
    (mismatch : ∀ h ∈ expected, h.alg = actual.alg → h.digest ≠ actual.digest) (v : Verified) :
    accept expected data actual size ≠ .ok v := by
  intro accepted
  obtain ⟨_, h, mem, alg, digest⟩ := (accept_iff _ _ _ _).mp ⟨v, accepted⟩
  exact mismatch h mem alg digest

end Vnpm.Integrity

namespace Vnpm.Binary

theorem canonical (s : String) (data : ByteArray) (h : decode64 s = some data) :
    base64 data = s := by
  simp only [decode64, guard] at h
  split at h
  · cases h
    simp_all
  · cases h

end Vnpm.Binary
