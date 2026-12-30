import Vnpm.Runtime.Digest

namespace Vnpm.Integrity

theorem parse_empty : parse "" = [] := by
  rw [Integrity.parse,String.splitToList,String.splitAux]
  have e : String.Pos.Raw.atEnd "" 0 = true := by decide
  have f : String.Pos.Raw.extract "" 0 0 = "" := by decide
  have bad : Integrity.parseHash "" = none := by
    have name := (String.append_eq_empty_iff.mp (String.takeWhile_append_dropWhile
      (s := "") (pat := fun c : Char => c != '-'))).1
    simp [Integrity.parseHash,Integrity.algorithms,Integrity.Algorithm.label,name]
  simp [e,f,bad]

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

namespace Vnpm.Runtime.Digest

open Vnpm.Integrity

theorem checked_iff (alg : Algorithm) (raw out : ByteArray) :
    checked alg raw = .ok out ↔ raw.size = alg.bytes ∧ raw = out := by
  unfold checked
  split <;> simp_all

theorem bad_width (alg : Algorithm) (raw : ByteArray) (h : raw.size ≠ alg.bytes) :
    checked alg raw = .error ("digest backend failed for " ++ alg.label) := by
  simp [checked, h]

theorem unambiguous_algorithm (a b : Algorithm) (bytes x y : ByteArray)
    (hx : checked a bytes = .ok x) (hy : checked b bytes = .ok y) :
    a = b ∧ x = y := by
  obtain ⟨ha, rfl⟩ := (checked_iff _ _ _).mp hx
  obtain ⟨hb, rfl⟩ := (checked_iff _ _ _).mp hy
  have eq := ha.symm.trans hb
  cases a <;> cases b <;> simp_all [Algorithm.bytes]

end Vnpm.Runtime.Digest
