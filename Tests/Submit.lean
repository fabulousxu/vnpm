import Lean.Data.Json
import Vnpm.Runtime.Submit

namespace Tests.Submit

open Vnpm Config Vnpm.Runtime.HttpClient Registry.Http Registry.Submit

def check (raw : String) : IO Lean.Json := do
  let .ok obj := Json.parse raw | throw (IO.userError "invalid write request")
  let flag := fun key => obj.get key == .bool true
  let bindings : Bindings := [("cache",.text (obj.text "cache")),
    ("registry",.text (obj.text "base")), ("fetch-retries",.number (if flag "retry" then 1 else 0)),
    ("fetch-retry-mintimeout",.number 1), ("offline",.flag (flag "offline")),
    ("dry-run",.flag (flag "dry"))]
  let cfg := Layers.set {} .cli {bindings}
  let defaults := [("user-agent","vnpm-test"), ("npm-auth-type","web"), ("npm-command","write-test"),
    ("accept","*/*"), ("accept-encoding","gzip,deflate"), ("connection","keep-alive")]
  let cl : Client := ⟨cfg,"write-test",⟨"24","linux","x64"⟩,defaults,← IO.mkRef {},{}⟩
  let req : Request := {url := obj.text "url"}
  let method := obj.text "method"
  let result ← if method == "GET" then do
      let response ← cl.fetch req
      pure (response.map some)
    else do
      let some verb := [Method.put,.post,.delete,.patch].find? (·.text == method) |
        throw (IO.userError "unknown method")
      let mut data := none
      if let some s := (obj.get "body").string? then
        let some bytes := Binary.decode64 s | throw (IO.userError "invalid body")
        data := some bytes
      cl.submit (obj.text "base") req {method := verb, data, contentType := obj.text "mime"}
  match result with
  | .error e => return Lean.toJson ["error",e.code]
  | .ok none => return Lean.toJson ["dry"]
  | .ok (some r) =>
    if r.status >= 400 then return Lean.toJson ["error","E" ++ toString r.status]
    return Lean.toJson [toString r.status,Binary.base64 r.body]

def run : IO Unit := do
  let some base := Registry.Address.parse "https://example.invalid/p/" | throw (IO.userError "base")
  let change := json .post (.obj [("a", .str "@body\n")])
  unless change.data == some "{\"a\":\"@body\\n\"}".toUTF8 && attempts 3 (some change) == 0 &&
      (continueWith 302 (some change)).isNone &&
      (continueWith 307 (some change)).isSome do throw (IO.userError "POST handling")
  for (path,valid) in [("https://example.invalid/p/a",true),("https://example.invalid/p",false),
      ("https://example.invalid/prefix",false),("https://example.invalid/p/%2e%2e/x",false),
      ("http://example.invalid/p/a",false),("https://example.invalid:444/p/a",false)] do
    let some dest := Registry.Address.parse path | throw (IO.userError "target")
    unless under base dest == valid do throw (IO.userError ("submit scope: " ++ path))
  let bytes := ByteArray.mk #[65,0,255,66,10]
  let file ← Runtime.Payload.withBody (some bytes) fun file => do
    let some p := file | throw (IO.userError "missing payload path")
    unless (← IO.FS.readBinFile p) == bytes do throw (IO.userError "payload changed")
    return System.FilePath.mk p
  if ← file.pathExists then throw (IO.userError "payload descriptor left open")
  IO.println "Write request body, redirect handling, retries and registry prefix checks passed."

end Tests.Submit
