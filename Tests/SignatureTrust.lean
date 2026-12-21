import Vnpm.Audit.Attestation

namespace Tests.SignatureTrust

open Vnpm Config Audit.Signatures Audit.Trust Audit.Attestation

def proof (claims : Json) (key : String) :=
  let sig := Json.obj [("keyid",.str key),("sig",.str "test-data")]
  let envelope := Json.obj [("signatures",.arr [sig]),("payload",.str (Binary.base64 claims.render.toUTF8))]
  let tlog := Json.obj [("tlogEntries",.arr [.obj [("integratedTime",.str "100")]])]
  let bundle := Json.obj [("verificationMaterial",tlog),("dsseEnvelope",envelope)]
  Json.obj [("predicateType",claims.get "predicateType"),("bundle",bundle)]

def run : IO Unit := do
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
