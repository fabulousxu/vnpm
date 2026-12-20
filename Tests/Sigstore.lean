import Vnpm.Runtime.Sigstore
import Lean.Data.Json

namespace Tests.Sigstore

open Vnpm Runtime.Sigstore

def probe (raw : String) : IO Lean.Json := do
  let .ok doc := Json.parse raw | throw (IO.userError "bad trust probe")
  let ctx : Config.Context := {
    cwd := "/",home := doc.text "home",nodeExe := doc.text "node",appRoot := doc.text "root"
    env := [("NODE_OPTIONS","--invalid-option"),("npm_config_registry","https://example.invalid/")]}
  match ← checkSeed ctx (doc.get "bundle") with
  | .ok () => return Lean.toJson "verified"
  | .error e => return Lean.toJson e

def run : IO Unit := do
  for bad in ["","null","{}","{\"ok\":\"true\"}","{\"error\":\"ESIGSTORE\"}","{\"ok\":1}"] do
    if (result bad.toUTF8).isOk then throw (IO.userError "invalid provider response")
  let body := "{\"subject\":[{\"name\":\"p\"}]}"
  let envelope := Json.obj [("payload",.str (Binary.base64 body.toUTF8)),
                            ("payloadType",.str Registry.Provenance.payloadType)]
  let response := Json.obj [("bundle",.obj [("dsseEnvelope",envelope)])]
  unless (signed body response).isOk && !(signed (body ++ " ") response).isOk &&
      !(signed body .null).isOk do throw (IO.userError "signed byte identity")
  IO.println "Sigstore protocol status and payload binding passed."

end Tests.Sigstore
