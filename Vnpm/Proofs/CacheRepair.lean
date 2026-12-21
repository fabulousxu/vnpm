import Vnpm.Runtime.CacheRepair
import Vnpm.Arborist.IntegrityError
import Vnpm.Proofs.Cache

namespace Vnpm.Runtime.CacheRepair

open Integrity

theorem address_iff (claim : String) (h : Hash) (parts : List String) :
    address claim = some (h,parts) ↔ parse claim = [h] ∧ Cache.content h = some parts := by
  unfold address
  cases parse claim with
  | nil => simp
  | cons first rest =>
    cases rest <;> simp [Option.bind_eq_some_iff] <;> grind

theorem content_address {claim : String} {h : Hash} {parts : List String}
    (ok : address claim = some (h,parts)) :
    ∃ bytes : ByteArray, bytes.size = h.alg.bytes ∧ Binary.base64 bytes = h.digest ∧
      parts = "content-v2" :: h.alg.label :: Cache.segments bytes :=
  Cache.digest_path _ _ ((address_iff ..).mp ok).2

theorem single_algorithm (h : Hash) : strongest [h] = some h.alg := by
  cases h with
  | mk alg digest options => cases alg <;> rfl

theorem evict_iff (expected measured : Hash) (n : Nat) (regular canonical : Bool) :
    evict expected measured n regular canonical = true ↔
      regular = true ∧ canonical = true ∧ n = 1 ∧ expected.alg = measured.alg ∧
        expected.digest ≠ measured.digest := by
  simp [evict, matchesDigest, single_algorithm]
  grind

theorem preserve_alias {h other : Hash} {n : Nat} {regular canonical : Bool}
    (alias : n ≠ 1 ∨ canonical = false) :
    evict h other n regular canonical = false := by
  apply Bool.eq_false_iff.mpr
  intro yes
  have := (evict_iff ..).mp yes
  grind

theorem preserve_verified (h : Hash) (verified : Verified) (hs : verified.expected = [h])
    (n : Nat) (regular canonical : Bool) : evict h verified.measured n regular canonical = false := by
  have ok := verified.accepted
  simp [evict, ← hs, ok]

end Vnpm.Runtime.CacheRepair

namespace Vnpm.Arborist.IntegrityError

theorem matching_iff (hs : List Integrity.Hash) (alg : Integrity.Algorithm) (h : Integrity.Hash) :
    h ∈ matching hs alg ↔ h ∈ hs ∧ h.alg = alg := by
  simp [matching]

end Vnpm.Arborist.IntegrityError
