import Vnpm.Api.PackReceipt
import Vnpm.Proofs.Integrity

namespace Vnpm.Api.PackReceipt

open Integrity

theorem inspection (manifest : Except String Json) (h : Hash) (out : Wire.Packet) :
    inspect manifest h = .ok out ↔
      ∃ pkg, manifest = .ok pkg ∧ h.alg = .sha512 ∧ h.digest ≠ "" ∧
        out.metadata = .arr [pkg,.str h.digest] ∧ out.body = ByteArray.empty := by
  cases manifest
  · simp [inspect]
  · cases out
    simp only [inspect]
    split <;> simp_all
    exact and_congr eq_comm eq_comm

theorem unreadable (message : String) (h : Hash) :
    inspect (.error message) h = .error {code := "TAR_BAD_ARCHIVE",message} := rfl

theorem pin_accepts (digest : String) (data : ByteArray) (h : Hash) :
    (∃ v, accept [pin digest] data h = .ok v) ↔
      h.alg = .sha512 ∧ h.digest = digest := by
  rw [accept_iff]
  simp [pin,strongest,algorithms,eq_comm]

theorem can_release (digest : String) (data : ByteArray) (h : Hash) :
    (∃ out, release digest data h = .ok out) ↔
      digest ≠ "" ∧ h.alg = .sha512 ∧ h.digest = digest := by
  rw [← pin_accepts digest data h]
  by_cases nonempty : digest = ""
  · simp [release,nonempty]
  · unfold release
    cases accept [pin digest] data h <;> simp [nonempty]

theorem refused (digest : String) (data : ByteArray) (h : Hash)
    (issued : digest ≠ "") (diff : h.digest ≠ digest) :
    release digest data h = .error changed := by
  simp [release,issued]
  split
  · rfl
  · rename_i v valid
    exact False.elim (diff ((pin_accepts _ _ _).mp ⟨v,valid⟩).2)

theorem released (digest : String) (data : ByteArray) (h : Hash) (out : Wire.Packet)
    (ok : release digest data h = .ok out) :
    out.body = data ∧ out.metadata = .str h.render := by
  unfold release at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  rename_i verified accepted
  obtain ⟨bytes,measured,_⟩ := accept_inputs _ _ _ _ _ accepted
  cases ok
  exact ⟨bytes,congrArg (fun hash : Hash => Json.str hash.render) measured⟩

theorem consistent (manifest : Except String Json) (first second : Hash)
    (pkg : Json) (digest : String) (bytes : ByteArray) (out : Wire.Packet)
    (read : inspect manifest first = .ok {metadata := .arr [pkg,.str digest]})
    (sent : release digest bytes second = .ok out) :
    manifest = .ok pkg ∧ first.alg = .sha512 ∧ second.alg = .sha512 ∧
      first.digest = second.digest ∧ out.body = bytes := by
  obtain ⟨doc,parsed,alg,_,fields,_⟩ := (inspection ..).mp read
  simp at fields
  obtain ⟨rfl,rfl⟩ := fields
  obtain ⟨_,kind,value⟩ := (can_release ..).mp ⟨out,sent⟩
  exact ⟨parsed,alg,kind,value.symm,(released _ _ _ _ sent).1⟩

end Vnpm.Api.PackReceipt
