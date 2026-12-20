import Vnpm.Registry.Provenance
import Vnpm.Runtime.Digest
import Lean.Data.Json

namespace Tests.Provenance

open Vnpm Registry.Provenance

def probe (raw : String) : IO Lean.Json := do
  let .ok doc := Json.parse raw | throw (IO.userError "bad provenance input")
  let env := (doc.get "env").fields.map fun (k,v) => (k,v.string?.getD "")
  let input := doc.get "subject"
  let s : Subject := ⟨input.text "name",(input.get "digest").text "sha512"⟩
  if let some bundle := doc.get? "bundle" then
    match inspect s bundle with
    | .error e => return Lean.toJson ["error",e]
    | .ok () => return Lean.toJson ["subject", (attachment bundle).render]
  return Lean.toJson [provider env,payloadType,((build env s).map fun j => j.render).getD ""]

def run : IO Unit := do
  let pkg := Json.obj [("name",.str "@s/pkg"),("version",.str "1.2.3")]
  let opts : Registry.Publish.Options := {registry := "https://example.invalid/",nodeVersion := "24.0.0"}
  let .ok r := Registry.Publish.prepare ⟨"/x","/h"⟩ pkg opts | throw (IO.userError "release")
  let .ok s := subject r (← Runtime.digest .sha512 "abc".toUTF8) | throw (IO.userError "subject")
  let env := [("GITLAB_CI","true"),("CI_PIPELINE_ID","1"),("NPM_ID_TOKEN","never-embedded")]
  let some doc := build env s | throw (IO.userError "CI not recognized")
  let bundle := Json.obj [("dsseEnvelope",.obj [("payload",.str (Binary.base64 doc.render.toUTF8))])]
  unless s.name == "pkg:npm/%40s/pkg@1.2.3" && s.sha512.startsWith "ddaf35a193617aba" &&
      s.sha512.length == 128 && !doc.render.contains "never-embedded" && (inspect s bundle).isOk &&
      !(inspect {s with sha512 := ""} bundle).isOk && !(inspect {s with name := "other"} bundle).isOk &&
      !(inspect s .null).isOk && !(check s (doc.set "subject" (.arr [s.json,s.json]))).isOk do
    throw (IO.userError "provenance subject or parameters")
  IO.println "SLSA statement structure, subject and digest binding passed."

end Tests.Provenance
