import Vnpm.Audit.Attestation
import Vnpm.CLI.SignatureReport
import Vnpm.Runtime.SignatureTrust

namespace Tests.SignatureTrust

open Vnpm Config Audit.Signatures Audit.Trust Audit.Attestation

def proof (claims : Json) (key : String) :=
  let sig := Json.obj [("keyid",.str key),("sig",.str "test-data")]
  let envelope := Json.obj [("signatures",.arr [sig]),("payload",.str (Binary.base64 claims.render.toUTF8))]
  let tlog := Json.obj [("tlogEntries",.arr [.obj [("integratedTime",.str "100")]])]
  let bundle := Json.obj [("verificationMaterial",tlog),("dsseEnvelope",envelope)]
  Json.obj [("predicateType",claims.get "predicateType"),("bundle",bundle)]

-- test/lib/commands/audit.js: TUF errors and JSON output with invalid attestations.
-- Exercise the production error renderers with the upstream provider failure.
def upstreamErrors : IO Unit := do
  let failure := Json.obj [("message",.str "error refreshing TUF metadata")]
  let result := Runtime.SignatureTrust.providerFailure {} failure
  unless result.exitCode == 1 && result.stdout.isEmpty &&
      result.stderr == "npm error error refreshing TUF metadata\n" do
    throw (IO.userError "TUF provider diagnostic")
  let base := "https://registry.npmjs.org/"
  let info : Info := ⟨"sigstore","1.0.0","node_modules/sigstore",base,"dependencies"⟩
  let integrity := "sha512-e+qfbn/zf1+rCza/BhIA//Awmf0v1pa5HQS8Xk8iXrn9bgytytVLqYD0P7NSqZ6IELTgq+tcDvLPkQjNHyWLNg=="
  let resolved := base ++ "sigstore/-/sigstore-1.0.0.tgz"
  let m : Metadata := ⟨info,some resolved,some integrity,missingTime,[],none⟩
  let .ok want := expected m | throw (IO.userError "attestation metadata")
  let claims := Registry.Provenance.statement want true (.obj [])
  let signature := "MEYCIQD10kAn3lC/1rJvXBtSDckbqkKEmz369gPDKb4lG4zMKQIhAP1+RhbMcASsfXhxpXKNCAjJb+3Av3Br95eKD7VL/BEB"
  let dsse := Json.obj [("payload",.str (Binary.base64 claims.render.toUTF8)),
    ("signatures",.arr [.obj [("keyid",.str ""),("sig",.str signature)]])]
  let .ok item := entry (.obj [("predicateType",claims.get "predicateType"),
      ("bundle",.obj [("dsseEnvelope",dsse)])]) | throw (IO.userError "attestation entry")
  let reject : Json → Option String → IO (Except String Unit) := fun _ _ =>
    pure (.error "artifact signature verification failed")
  let .ok (.error problem) ← (validate m [] reject [item]).run |
    throw (IO.userError "expected an attestation rejection")
  let checked : Checked :=
    {info,supported := true,verdict := .error problem,integrity := m.integrity,resolved := m.resolved}
  let report : Report := ⟨[checked]⟩
  let .ok text := CLI.SignatureReport.render report 0 true false false |
    throw (IO.userError "missing invalid attestation report")
  -- tap-snapshots/test/lib/commands/audit.js.test.cjs, matching the complete JSON.
  let snapshot := r#"{
  "invalid": [
    {
      "code": "EATTESTATIONVERIFY",
      "message": "sigstore@1.0.0 failed to verify attestation: artifact signature verification failed",
      "integrity": "sha512-e+qfbn/zf1+rCza/BhIA//Awmf0v1pa5HQS8Xk8iXrn9bgytytVLqYD0P7NSqZ6IELTgq+tcDvLPkQjNHyWLNg==",
      "keyid": "",
      "location": "node_modules/sigstore",
      "name": "sigstore",
      "registry": "https://registry.npmjs.org/",
      "resolved": "https://registry.npmjs.org/sigstore/-/sigstore-1.0.0.tgz",
      "signature": "MEYCIQD10kAn3lC/1rJvXBtSDckbqkKEmz369gPDKb4lG4zMKQIhAP1+RhbMcASsfXhxpXKNCAjJb+3Av3Br95eKD7VL/BEB",
      "predicateType": "https://slsa.dev/provenance/v0.2",
      "type": "dependencies",
      "version": "1.0.0"
    }
  ],
  "missing": []
}"#
  unless report.exitCode == 1 && text == snapshot do
    throw (IO.userError "invalid attestation snapshot")

def run : IO Unit := do
  upstreamErrors
  let base := "https://registry.invalid/mirror/"
  let settings : Layer := {bindings := [("registry",.text base),("cache",.text "/home/a/.npm")]}
  let cfg := Layers.set {} .user settings
  let .ok selected := source cfg base | throw (IO.userError "trusted source")
  let project := Layers.set {} .project settings
  unless selected.target == "registry.invalid/mirror/keys.json" &&
      cachePath cfg "/work" == some "/home/a/.npm/_tuf" && cachePath cfg "/home/a" == none &&
      cachePath project "/work" == none do throw (IO.userError "trust source and cache")
  for (layers,url) in [(project,base),(cfg,"https://registry.invalid/"),(cfg,base ++ "?key=other"),
      (cfg,base ++ "#frag"),(cfg.set .cli {bindings := [("strict-ssl",.flag false)]},base)] do
    if let .ok _ := source layers url then throw (IO.userError "untrusted source")
  let empty := Json.obj [("target",.str selected.target),("status",.str "verified"),("text",.str "{\"keys\":[]}")]
  let absent := empty.set "status" (.str "unlisted")
  let .ok [(_,Decision.verified []),(_,Decision.unlisted)] :=
    decodeAll [selected,selected] [empty,absent] | throw (IO.userError "TUF status")
  for xs in [[],[empty,empty],[empty.set "target" (.str "other")],[absent.set "status" (.str "unknown")],
      [empty.set "text" (.str "{}")],[empty.set "text" (.str "{")]] do
    if let .ok _ := decodeAll [selected] xs then throw (IO.userError "invalid TUF response")
  let read := fun (url : String) => if url == base ++ "-/npm/v1/keys" then some [Key.mk "k" "abc" none] else none
  unless authority selected (.verified []) read == some [] && authority selected .unlisted read == read (base ++ "-/npm/v1/keys") do
    throw (IO.userError "empty key set must remain authoritative")
  let url := fun path => Audit.Attestation.endpoint selected.url (.obj [("url",.str path)])
  let good := "-/npm/v1/attestations/a@1"
  let some routed := url ("https://other.invalid/mirror/" ++ good ++ "?x=1") |
    throw (IO.userError "attestation route")
  unless routed.format == base ++ good do throw (IO.userError "cross origin URL")
  for path in [base,base ++ "-/npm/v1/attestations/",base ++ "other",base ++ good ++ "/../../user"] do
    if (url path).isSome then throw (IO.userError "attestation path restriction")
  let info : Info := ⟨"@s/p","1.0.0","node_modules/@s/p",base,"dependencies"⟩
  let bytes : ByteArray := ⟨Array.replicate 64 42⟩
  let integrity := "sha512-" ++ Binary.base64 bytes
  let m : Metadata := ⟨info,none,some integrity,missingTime,[],none⟩
  let .ok want := expected m | throw (IO.userError "subject")
  unless want.name == "pkg:npm/%40s/p@1.0.0" && want.sha512 == Binary.hex bytes do
    throw (IO.userError "PURL and digest")
  for value in [none,some "sha512-YQ==",some (integrity ++ " " ++ integrity),some ("sha1-" ++ Binary.base64 bytes)] do
    if let .ok _ := expected {m with integrity := value} then throw (IO.userError "invalid SHA512")
  let claims := Registry.Provenance.statement want false (.obj [])
  let k : Key := ⟨"k","a2V5",some "1970-01-01T00:01:40.001Z"⟩
  let raw := [proof claims "",proof claims k.id]
  let parse := fun ring xs => records info.id ring (.obj [("attestations",.arr xs)])
  let .ok [e,other] := parse [k] raw | throw (IO.userError "attestation input")
  for xs in [[],raw,[.null]] do
    if let .ok _ := parse [] xs then throw (IO.userError "missing attestations or key")
  let expired := {k with expires := some "1970-01-01T00:01:40Z"}
  if let .ok _ := selectKey info.id [expired] other then throw (IO.userError "expired signing key")
  let calls ← IO.mkRef ([] : List (Json × Option String))
  let check := fun bundle key => do
    calls.modify (· ++ [(bundle,key)])
    return if key.isSome then .error "rejected" else .ok ()
  let .ok (.error problem) ← (validate m [k] check [e,other,e]).run |
    throw (IO.userError "verifier failure")
  unless problem.problem == .attestation && (← calls.get) == [(e.bundle,none),(other.bundle,some k.bytes)] do
    throw (IO.userError "key selection or failure propagation")
  calls.set []
  for modified in [claims.set "subject" (.arr []),claims.set "subject" (.arr [want.json,want.json]),
      claims.set "subject" (.arr [want.json.set "name" (.str "pkg:npm/p@1.0.0")]),
      claims.set "subject" (.arr [want.json.set "digest" .null]),claims.set "predicateType" (.str "")] do
    let .ok items := parse [] [proof modified ""] | throw (IO.userError "invalid test shape")
    let .error err ← (validate m [] check items).run | throw (IO.userError "unauthorized evidence")
    unless err.code == "EATTESTATIONSUBJECT" && (← calls.get).isEmpty do throw (IO.userError "subject failure")
  let .ok (.ok _) ← (validate m [] check [e]).run | throw (IO.userError "keyless validation")
  unless (← calls.get) == [(e.bundle,none)] do throw (IO.userError "keyless verifier")
  IO.println "TUF authority, attestation subjects, key selection and verifier calls passed."

end Tests.SignatureTrust
