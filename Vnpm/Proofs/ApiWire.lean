import Vnpm.Runtime.ApiWire
import Vnpm.Proofs.Integrity

namespace Vnpm.Api.Wire

theorem recover_word (n : Nat) (small : n < 4294967296) :
    nat (n/16777216).toUInt8 (n/65536).toUInt8 (n/256).toUInt8 n.toUInt8 = n := by
  simp only [nat,Nat.toUInt8,UInt8.toNat_ofNat']
  omega

theorem width (s : Sizes) : (header s).length = 8 := by rfl

theorem limits (maximum : Nat) (s t : Sizes) :
    bounded maximum s = .ok t ↔ s.json ≤ limit ∧ s.body ≤ maximum ∧ s = t := by
  unfold bounded
  split <;> simp_all <;> omega

theorem round_trip (s : Sizes) (valid : bounded Runtime.Archive.limit s = .ok s) :
    parse (header s) = .ok s := by
  obtain ⟨json,body,_⟩ := (limits ..).mp valid
  have m : s.json < 4294967296 := Nat.lt_of_le_of_lt json (by decide)
  have n : s.body < 4294967296 := Nat.lt_of_le_of_lt body (by decide)
  simp only [header, word, List.cons_append, List.nil_append, parse, recover_word _ m, recover_word _ n]

theorem parsed_width (raw : List UInt8) (s : Sizes) (ok : parse raw = .ok s) :
    raw.length = 8 := by
  unfold parse at ok
  split at ok <;> first | rfl | contradiction

theorem accepted (s : Sizes) (raw body extra : ByteArray) (payload : String × Json) :
    check s raw body extra = .ok payload ↔
      raw.size = s.json ∧ body.size = s.body ∧ extra.size = 0 ∧ decode raw = .ok payload := by
  simp only [check, Bool.and_eq_true,beq_iff_eq]
  split
  · simp_all
  · rename_i h
    exact ⟨fun bad => by contradiction, fun t => (h ⟨⟨t.1,t.2.1⟩,t.2.2.1⟩).elim⟩

theorem response_body (maximum : Nat) (reply : Reply) : (outgoing maximum reply).body.size ≤ maximum := by
  cases reply with
  | error e => exact Nat.zero_le _
  | ok p =>
    simp only [outgoing]
    split
    · exact Nat.zero_le _
    · rename_i h
      exact ((limits ..).mp h).2.1

theorem error_body (maximum : Nat) (err : Error) : (outgoing maximum (.error err)).body.size = 0 := by
  rfl

theorem transmitted (maxBody : Nat) (p : Packet) (sent : (outgoing maxBody (.ok p)).body.size ≠ 0) :
    (outgoing maxBody (.ok p)).body = p.body ∧
    (outgoing maxBody (.ok p)).metadata = (answer (.ok p.metadata)).render.toUTF8 := by
  simp only [outgoing] at *
  split at sent <;> simp_all [failure]

end Vnpm.Api.Wire

namespace Vnpm.Api.Archive

open Integrity

theorem unknown_algorithm (text : String) (noneFound : strongest (Integrity.parse text) = none) :
    algorithm (some text) = .error (failure Integrity.invalid) := by
  simp [algorithm,noneFound]

theorem selected {text : String} {alg : Algorithm} (ok : algorithm (some text) = .ok alg) :
    strongest (Integrity.parse text) = some alg := by
  simp only [algorithm] at ok
  split at ok
  · cases ok
    assumption
  · contradiction

theorem verified_payload (text : String) (bytes : ByteArray) (actual : Hash) (out : Wire.Packet)
    (ok : checked (some text) bytes actual = .ok out) :
    out.body = bytes ∧ out.metadata = .str actual.render ∧
    strongest (Integrity.parse text) = some actual.alg ∧
    ∃ h ∈ Integrity.parse text, h.alg = actual.alg ∧ h.digest = actual.digest := by
  simp only [checked] at ok
  split at ok
  · contradiction
  · rename_i v accepted
    cases ok
    obtain ⟨eq,measured,_⟩ := accept_inputs _ _ _ _ _ accepted
    exact ⟨eq,congrArg (fun m : Hash => Json.str m.render) measured,
      (accept_iff ..).mp ⟨v,accepted⟩⟩

theorem failed_no_output (text : String) (bytes : ByteArray) (actual : Hash)
    (bad : matchesDigest (Integrity.parse text) actual = false) (maxBody : Nat) :
    (Wire.outgoing maxBody (checked (some text) bytes actual)).body.size = 0 := by
  simp only [checked]
  split
  · exact Wire.error_body ..
  · rename_i v accepted
    have valid := (match_iff ..).mpr ((accept_iff ..).mp ⟨v,accepted⟩)
    simp [bad] at valid

end Vnpm.Api.Archive
