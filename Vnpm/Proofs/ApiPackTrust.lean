import Vnpm.Runtime.ApiTrust
import Vnpm.Proofs.RegistrySignature

namespace Vnpm.Api.PackTrust

open Audit.Signatures

theorem snapshot (name version uri : String) (time : Json) (claims : PackClaims.Plan)
    (entries : List Signature) (m : Metadata)
    (ok : manifest name version uri time claims entries = .ok m) :
    canonical m.info = true ∧ m.info.name = name ∧ m.info.version = version ∧
      m.resolved = some uri ∧ m.published = published time ∧ m.integrity = claims.sri.string? ∧
      m.signatures = entries ∧
      (entries ≠ [] → ∃ raw, m.integrity = some raw ∧ usable raw = true) := by
  simp only [manifest] at ok
  split at ok
  · contradiction
  rename_i valid
  simp at valid
  generalize hd : ({
    info := ⟨name,version,"","",""⟩, resolved := some uri,
    integrity := claims.sri.string?, published := published time, signatures := entries,
    attestations := none } : Metadata) = input at ok
  cases checked : guardIntegrity input with
  | error err => rw [checked] at ok; contradiction
  | ok value =>
    rw [checked] at ok
    cases ok
    obtain ⟨rfl,well⟩ := guarded _ _ checked
    cases hd
    exact ⟨valid.1,rfl,rfl,rfl,rfl,rfl,rfl,fun mem => well (.inl mem)⟩

theorem positive (m : Metadata) (answer : Except Audit.Signatures.Error (Except Failure Bool)) :
    reply m answer = .ok (.bool true) ↔ answer = .ok (.ok true) := by
  cases answer with
  | error => simp [reply]
  | ok decision => cases decision <;> simp [reply]

theorem unsigned (m : Metadata) (ring : List Key) (no : m.signatures = []) :
    reply m (assess m ring []) = .ok (.bool false) := by
  simp [assess,plan,no,review,reply,pure,Except.pure,bind,Except.bind]

theorem full_success (m : Metadata) (ring : List Key)
    (answers : List (Except Audit.Signatures.Error Bool))
    (yes : reply m (assess m ring answers) = .ok (.bool true)) :
    m.signatures ≠ [] ∧ answers = List.replicate m.signatures.length (.ok true) :=
  let result := authenticated m ring answers ((positive ..).mp yes)
  ⟨result.1,result.2.1⟩

theorem checked_every_key (m : Metadata) (ring : List Key)
    (answers : List (Except Audit.Signatures.Error Bool))
    (yes : reply m (assess m ring answers) = .ok (.bool true)) (sig : Signature)
    (mem : sig ∈ m.signatures) :
    ∃ j, Except.ok j ∈ plan m ring ∧ j.key ∈ ring ∧ j.key.id = sig.keyId ∧ j.signature = sig ∧
      j.key.valid (Registry.ReleaseTime.millis m.published) = true ∧
      ∃ digest, m.integrity = some digest ∧ j.message = m.info.id ++ ":" ++ digest :=
  every_signature _ _ _ ((positive ..).mp yes) sig mem

theorem short_reply (m : Metadata) (ring : List Key)
    (answers : List (Except Audit.Signatures.Error Bool))
    (wrong : answers.length ≠ m.signatures.length) :
    reply m (assess m ring answers) ≠ .ok (.bool true) := by
  exact fun h => wrong_count _ _ _ wrong ((positive ..).mp h)

theorem negative_answer (m : Metadata) (ring : List Key)
    (answers : List (Except Audit.Signatures.Error Bool)) (bad : Except.ok false ∈ answers) :
    reply m (assess m ring answers) ≠ .ok (.bool true) := by
  intro yes
  have count := (full_success m ring answers yes).2
  simp [count] at bad

end Vnpm.Api.PackTrust
