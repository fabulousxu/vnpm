import Vnpm.Registry.Download
import Vnpm.Proofs.Integrity
import Vnpm.Proofs.Object

namespace Vnpm.Archive

open Integrity

theorem public_integrity (t : Tarball) (tag : String) (pkg : Json) (reported : Bool) :
    let release := ((t.document tag pkg reported).get "versions").get (pkg.text "version" "undefined")
    let expected := if reported then Json.str t.payload.hash.render else .null
    release.get? "_integrity" = some expected ∧
      (release.get "dist").get? "integrity" = some expected ∧
      (release.get "dist").get? "tarball" = some (.str ("file:" ++ t.resolved)) := by
  let value := if reported then Json.str t.payload.hash.render else .null
  let dist := Json.obj [("tarball", .str ("file:" ++ t.resolved)), ("integrity", value)]
  let raw := if reported then t.manifest pkg else (t.manifest pkg).set "_integrity" .null
  have selected : ((t.document tag pkg reported).get "versions").get (pkg.text "version" "undefined") =
      raw.set "dist" dist := by
    simp [Tarball.document, Json.get, Json.get?, Json.fields, List.lookup, raw, dist, value]
  dsimp only
  rw [selected,Json.get_set_other (by decide : "_integrity" ≠ "dist")]
  have field : (raw.set "dist" dist).get "dist" = dist := by simp [Json.get,Json.get_set]
  rw [field]
  refine ⟨?_,rfl,rfl⟩
  cases reported <;> simp [raw,Tarball.manifest,Json.get_set,
    Json.get_set_other (by decide : "_integrity" ≠ "_from"),
    Json.get_set_other (by decide : "_integrity" ≠ "_resolved")]

theorem claimed_content (sri : String) (bytes : ByteArray) (hash : Hash) (p : Payload)
    (h : capture (some sri) bytes hash = .ok p) :
    ∃ v : Verified, p = .checked v ∧ v.data = bytes ∧ v.measured = hash ∧ v.expected = parse sri := by
  unfold capture at h
  cases ha : accept (parse sri) bytes hash none with
  | error => simp [ha, Except.map] at h
  | ok v =>
    simp [ha, Except.map] at h
    exact ⟨v, h.symm, accept_inputs _ _ _ _ _ ha⟩

theorem mismatch_rejected (sri : String) (bytes : ByteArray) (hash : Hash)
    (mismatch : ∀ h ∈ parse sri, h.alg = hash.alg → h.digest ≠ hash.digest) (p : Payload) :
    capture (some sri) bytes hash ≠ .ok p := by
  intro h
  obtain ⟨v, _, _, hm, he⟩ := claimed_content _ _ _ _ h
  have evidence := verified_evidence v
  rw [hm, he] at evidence
  obtain ⟨_, witness, mem, alg, digest⟩ := evidence
  exact mismatch witness mem alg digest

theorem capture_preserves (expected : Option String) (bytes : ByteArray) (hash : Hash) (p : Payload)
    (h : capture expected bytes hash = .ok p) : p.data = bytes ∧ p.hash = hash := by
  cases expected with
  | none =>
    simp [capture] at h
    subst p
    exact ⟨rfl, rfl⟩
  | some sri =>
    obtain ⟨v, rfl, data, measured, _⟩ := claimed_content _ _ _ _ h
    exact ⟨data, measured⟩

end Vnpm.Archive

namespace Vnpm.Registry.Download

theorem preserves_origin (t : Target) : t.request.url = t.url ∧ t.request.packageId = t.packageId :=
  ⟨rfl, rfl⟩

theorem sends_claim (t : Target) :
    t.request.headers.lookup "pacote-integrity" = t.expected := by
  cases t with
  | mk url origin id label expected cache =>
    cases expected <;> rfl

theorem no_replacement (cfg : Config.Layers) (raw url : String)
    (normalized : Config.url? raw = some url) (safe : Http.safeUrl url = true)
    (never : cfg.string "replace-registry-host" "npmjs" = "never") :
    replaceHost cfg raw = .ok url := by
  simp [replaceHost, normalized, safe, never, pure, Except.pure]

end Vnpm.Registry.Download
