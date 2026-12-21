import Vnpm.Runtime.ApiTrust
import Vnpm.Proofs.RegistrySignature
import Vnpm.Proofs.SignatureTrust

namespace Vnpm.Api.PackAttest

open Audit.Signatures Audit.Attestation Registry

theorem digest_required (m out : Metadata) (descriptor : Json)
    (ok : manifest m descriptor = .ok out) :
    out.info = m.info ∧ out.attestations = some descriptor ∧ out.integrity = m.integrity ∧
    ∃ raw, out.integrity = some raw ∧ usable raw = true := by
  unfold manifest at ok
  cases hg : guardIntegrity {m with attestations := some descriptor} with
  | error => rw [hg] at ok; contradiction
  | ok value =>
    rw [hg] at ok
    cases ok
    obtain ⟨rfl,h⟩ := guarded _ _ hg
    exact ⟨rfl,rfl,rfl,h (.inr rfl)⟩

theorem scoped_endpoint (base dest : Address.URL) (strict : Bool) (descriptor : Json)
    (ok : target base strict descriptor = .ok dest) :
    strict = true ∧ Oidc.secure base = true ∧ base.query = "" ∧
    Submit.under base dest = true ∧ dest.query = "" ∧
    dest.path.startsWith ((base.path.dropSuffix "/").toString ++ "/-/npm/v1/attestations/") = true := by
  simp only [target] at ok
  split at ok
  · contradiction
  rename_i policy
  simp at policy
  cases selected : endpoint base descriptor with
  | none => rw [selected] at ok; contradiction
  | some url =>
    rw [selected] at ok
    cases ok
    exact ⟨policy.2,policy.1.1,policy.1.2,same_registry _ _ _ selected⟩

theorem rejected_transport (base : Address.URL) (descriptor : Json) :
    target base false descriptor = .error badTarget := by
  simp only [target,Bool.not_false,Bool.or_true,ite_true]
  rfl

theorem pinned (s : Subject) (ring : List Key) (first : Entry)
    (ok : checkSpec s ring first = .ok ()) :
    s.wanted.name = some s.metadata.info.name ∧ s.wanted.rawSpec = s.metadata.info.version := by
  unfold checkSpec at ok
  split at ok
  · rename_i h; simpa [exact] using h
  · cases h : selectKey s.metadata.info.id ring first <;> simp [h,bind,Except.bind,Except.mapError,throw] at ok

theorem home_only (home cwd path : String) (ok : permitted home cwd path = true) :
    Pack.absolute path = true ∧ path ≠ home ∧ home ∈ Config.Path.ancestors path := by
  simp [permitted] at ok
  exact ⟨ok.1.1.1.2,ok.1.1.2,ok.1.2⟩

theorem outside_project (home cwd path : String) (within : home ∈ Config.Path.ancestors cwd)
    (nested : cwd ≠ home) (inside : cwd ∈ Config.Path.ancestors path) :
    permitted home cwd path = false := by
  simp [permitted,within,nested,inside]

theorem checked (m : Metadata) (answer : Except Audit.Signatures.Error (Except Failure Unit)) :
    reply m answer = .ok (.bool true) ↔ answer = .ok (.ok ()) := by
  cases answer with
  | error => simp [reply]
  | ok decision => cases decision <;> simp [reply]

/-- Specialize the same validator used by the process adapter to a given
    verifier response function. Every entry must pass on its own key. -/
theorem all_checked (m : Metadata) (ring : List Key)
    (check : Json → Option String → Id (Except String Unit)) (es : List Entry)
    (ok : reply m (validate m ring check es).run = .ok (.bool true)) :
    ∀ e ∈ es, ∃ selected, authorize m ring e = .ok selected ∧
      check e.bundle (selected.map Key.bytes) = .ok () := by
  have yes := (checked ..).mp ok
  clear ok
  induction es with
  | nil => simp
  | cons e es ih =>
    cases h : authorize m ring e with
    | error err =>
      rw [refused m ring check e es h] at yes
      contradiction
    | ok selected =>
      cases response : (check e.bundle (selected.map Key.bytes) : Except String Unit) with
      | error msg =>
        rw [failed m ring check e es h (msg := msg) response] at yes
        cases yes
      | ok _ =>
        rw [remaining m ring check e es h response] at yes
        intro item mem
        rcases List.mem_cons.mp mem with rfl | tail
        · exact ⟨selected,h,response⟩
        · exact ih yes item tail

end Vnpm.Api.PackAttest
