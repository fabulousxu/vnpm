import Vnpm.Api.ArbIdealExtract
import Vnpm.Proofs.ApiStore
import Vnpm.Proofs.Extract
import Vnpm.Proofs.Download

namespace Vnpm.Api.ArbIdealExtract

open Vnpm.Archive Install.Extract

theorem temporary_base (cache stem start : String) (ok : base cache stem = .ok start) :
    Pack.absolute cache = true ∧ cache ≠ "/" ∧ (stem = "" ∨ safePart stem = true) ∧
    start = cache ++ "/tmp/" ++ stem := by
  obtain ⟨_,loc,step⟩ := (bound_success ..).mp ok
  obtain ⟨abs,notRoot⟩ := (PackStore.location_ok ..).mp loc
  split at step
  · contradiction
  · rename_i allowed
    cases step
    refine ⟨abs,notRoot,?_,rfl⟩
    cases h : stem.isEmpty <;> simp [h] at allowed
    · exact .inr allowed
    · exact .inl (by simpa using h)

theorem private_name (start path : String) (ok : matchesDir start path = true) :
    ∃ suffix, path = start ++ suffix ∧ suffix.length = 6 ∧
      ∀ c ∈ suffix.toList, c.isAlphanum = true ∧ c.toNat < 128 := by
  unfold matchesDir at ok
  split at ok
  · contradiction
  · rename_i rest found
    refine ⟨rest.copy,String.eq_append_of_dropPrefix?_string_eq_some found,?_⟩
    simpa [List.all_eq_true] using ok

theorem accepted (cache stem path : String) (args result : Request)
    (ok : request cache stem path args = .ok result) :
    Pack.absolute cache = true ∧ cache ≠ "/" ∧ (stem = "" ∨ safePart stem = true) ∧
    result = args ∧ result.mask < 512 ∧ result.minimum < 512 ∧
    ∃ suffix, path = cache ++ "/tmp/" ++ stem ++ suffix ∧ suffix.length = 6 ∧
      ∀ c ∈ suffix.toList, c.isAlphanum = true ∧ c.toNat < 128 := by
  obtain ⟨start,read,step⟩ := (bound_success ..).mp ok
  obtain ⟨abs,notRoot,safe,rfl⟩ := temporary_base _ _ _ read
  cases named : matchesDir (cache ++ "/tmp/" ++ stem) path with
  | false => simp [named,bind,Except.bind] at step
  | true =>
    simp [named] at step
    split at step
    · contradiction
    · rename_i bound
      cases step
      simp at bound
      exact ⟨abs,notRoot,safe,rfl,bound.2,bound.1,private_name _ _ named⟩

theorem mode_limits (mode mask processMask minimum : Nat) (exe : Bool) :
    directoryMode mask processMask < 512 ∧
    Install.Extract.mode mode mask processMask exe minimum < 512 :=
  ⟨Nat.mod_lt _ (by decide),Nat.mod_lt _ (by decide)⟩

theorem received (claim : Option String) (bytes : ByteArray) (hash : Integrity.Hash)
    (s : Source) (ok : ArbIdealExtract.authorize claim bytes hash = .ok s) :
    s.claim = claim ∧ s.payload.data = bytes ∧ s.payload.hash = hash := by
  unfold ArbIdealExtract.authorize at ok
  cases read : capture claim bytes hash with
  | error e => simp [read,Except.mapError,bind,Except.bind] at ok
  | ok p =>
    have kept := capture_preserves _ _ _ _ read
    by_cases valid : allowed claim p = true
    · simp [read,Install.Extract.authorize,valid,Except.mapError,bind,Except.bind] at ok
      cases ok
      exact ⟨rfl,kept⟩
    · simp [read,Install.Extract.authorize,valid,Except.mapError,bind,Except.bind] at ok

theorem claimed (sri : String) (bytes : ByteArray) (hash : Integrity.Hash) (s : Source)
    (ok : ArbIdealExtract.authorize (some sri) bytes hash = .ok s) :
    ∃ v : Integrity.Verified, s.payload = .checked v ∧ v.data = bytes ∧ v.measured = hash ∧
      Integrity.matchesDigest (Integrity.parse sri) hash = true := by
  obtain ⟨claim,data,actual⟩ := received _ _ _ _ ok
  obtain ⟨v,checked,valid⟩ := checked_against_claim s sri claim
  rw [checked] at data actual
  change v.measured = hash at actual
  exact ⟨v,checked,data,actual,actual ▸ valid⟩

end Vnpm.Api.ArbIdealExtract
