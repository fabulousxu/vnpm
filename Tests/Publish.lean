import Vnpm.Registry.Publish
import Vnpm.Runtime.Digest
import Lean.Data.Json

namespace Tests.Publish

open Vnpm Registry.Publish

def report (e : Error) := Lean.toJson ["error",e.code,e.message]

def check (raw : String) : IO Lean.Json := do
  let .ok input := Json.parse raw | throw (IO.userError "invalid publish case")
  let opts : Options := {
    registry := input.text "registry", nodeVersion := input.text "nodeVersion"
    npmVersion := (input.get "npmVersion").string?, defaultTag := input.text "defaultTag" "latest"
    access := input.get "access", stage := input.get "stage" == .bool true}
  let release ← match prepare ⟨"/p","/home"⟩ (input.get "pkg") opts with
    | .error e => return report e
    | .ok r => pure r
  let some data := Binary.decode64 (input.text "data") | throw (IO.userError "invalid payload")
  let bytes : Payload := {data,shasum := Binary.hex (← Runtime.digest .sha1 data)
                          integrity := (← Runtime.measure .sha512 data).render}
  let doc ← match body release opts bytes with
    | .ok result => pure result
    | .error e => return report e
  let some req := request opts.stage false release doc | throw (IO.userError "missing publish request")
  return Lean.toJson [req.change.method.text,req.path,doc.render]

def run : IO Unit := do
  let opts : Options := {registry := "https://example.invalid/mirror/",nodeVersion := "24.0.0"}
  let ctx : Package.Spec.Context := ⟨"/p","/home"⟩
  let pkg := Json.obj [("name",.str "@s/p"),("version",.str "v2.0.0+test"),
                       ("patchedDependencies",.obj [("child",.str "local.patch")])]
  let .ok r := prepare ctx pkg opts | throw (IO.userError "publish prep")
  let bytes : Payload := ⟨"payload".toUTF8,"sum","integrity"⟩
  let .ok doc := body r opts bytes | throw (IO.userError "publish body")
  let m := (doc.get "versions").get "2.0.0"
  unless ((doc.get "_attachments").get r.filename).text "data" == "cGF5bG9hZA==" &&
      (m.get? "patchedDependencies").isNone && (m.get? "_npmVersion").isNone &&
      (m.get "dist").text "tarball" == "http://example.invalid/mirror/@s/p/-/@s/p-2.0.0.tgz" &&
      (request true true r doc).isNone && (request false true r doc).isNone do
    throw (IO.userError "publish metadata")
  for invalid in [pkg.set "private" (.bool true),pkg.set "packageExtensions" .null,
                  pkg.set "version" (.str "1.*"),pkg.erase "name"] do
    if (prepare ctx invalid opts).isOk then throw (IO.userError "invalid publish accepted")
  IO.println "Publish attachment, tarball name, prohibited fields and dry run passed."

end Tests.Publish
