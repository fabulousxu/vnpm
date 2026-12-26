import Vnpm.Registry.Attestation
import Vnpm.Runtime.Attestation

namespace Tests.Attestation

open Vnpm Registry Registry.Attestation

-- test/lib/commands/publish.js: optional visibility failures must leave
-- provenance disabled, without allowing a second line or a private field.
private def visibilityLogs (env : Config.Environment) (grant : Option Oidc.Grant) : IO Unit := do
  let base := ({} : Config.Layers).set .defaults {bindings := [("provenance", .flag false)]}
  for level in ["notice", "verbose", "silly", "silent"] do
    let cfg := base.set .cli {bindings := [("loglevel", .text level)]}
    for (error, expected) in [(some "Valid error", "Valid error"), (none, "Unknown error"),
        (some "", "Unknown error"), (some "one\ntwo", "***"), (some "Bearer fixture", "***"),
        (some "https://user:example@example.invalid", "***")] do
      let action := Runtime.Attestation.automaticSettings env cfg cfg grant (pure (.error error))
      let (.ok result, out) ← action.run.run {} | throw (IO.userError "visibility became fatal")
      let line := "npm verbose oidc Failed to set provenance with message: " ++ expected ++ "\n"
      let want := if ["verbose", "silly"].contains level then line else ""
      unless result.find "provenance" == some (.defaults, .flag false) && out.errors == want &&
          out.text.isEmpty do
        throw (IO.userError "optional provenance diagnostic or configuration")

def run : IO Unit := do
  let env := [("GITHUB_ACTIONS","true")]
  let claim := Binary.base64 "{\"repository_visibility\":\"public\"}".toUTF8
  let grant := some (Oidc.Grant.mk "key" "registry" ("e30." ++ claim ++ ".unused"))
  visibilityLogs env grant
  unless candidate env true "" grant && !candidate env false "" grant &&
      !candidate env true "file" grant && !candidate env true "" none &&
      !candidate (("CIRCLECI","yes")::env) true "" grant &&
      !(prerequisites env).isOk && plan false false true "f" == .conflict &&
      plan false false false "" == .plain && plan true false true "f" == .preview &&
      plan false true true "" == .offline do
    throw (IO.userError "attestation preconditions")
  let some u := Address.parse "https://example.invalid/identity?key=a+b" | throw (IO.userError "sample")
  let some req := actions u "synthetic" | throw (IO.userError "no request")
  unless req.url == "https://example.invalid/identity?key=a+b&audience=sigstore" &&
      (actions {u with scheme := "http"} "synthetic").isNone && (actions u "bad\nvalue").isNone do
    throw (IO.userError "signing request")
  let some sent := signingRequest u "synthetic" | throw (IO.userError "missing identity transport")
  unless sent.url == req.url && !sent.cache &&
      sent.headers == [("accept","application/json"),("authorization","Bearer synthetic"),
        ("user-agent","minipass-fetch/6.0.1 (+https://github.com/isaacs/minipass-fetch)"),
        ("accept-encoding","gzip,deflate"),("connection","keep-alive")] &&
      (signingRequest {u with scheme := "http"} "synthetic").isNone &&
      (signingRequest u "").isNone && (signingRequest u "bad\nvalue").isNone do
    throw (IO.userError "signing identity transport")
  let opts : Publish.Options := {registry := "https://example.invalid/",nodeVersion := "24.0.0"}
  let pkg := Json.obj [("name",.str "p"),("version",.str "1.2.3")]
  let .ok r := Publish.prepare ⟨"/x","/h"⟩ pkg opts | throw (IO.userError "release")
  let .ok s := Provenance.subject r "bytes".toUTF8 | throw (IO.userError "subject")
  let some message := Provenance.build env s | throw (IO.userError "message")
  let b := Json.obj [("dsseEnvelope",.obj [("payload",.str (Binary.base64 message.render.toUTF8))])]
  let calls ← IO.mkRef #[]
  let deny := fun j => do calls.modify (·.push j); pure (Except.error "rejected" : Except String Unit)
  let .error msg ← supplied s r pkg b deny | throw (IO.userError "provenance accepted on verifier failure")
  let .error missing ← supplied s r pkg .null deny | throw (IO.userError "empty bundle accepted")
  unless msg == "rejected" && missing == Provenance.noPayload && (← calls.get) == #[b] do
    throw (IO.userError "subject and verification order")
  IO.println "CI claims, signing request, preview and failed verification checks passed."

end Tests.Attestation
