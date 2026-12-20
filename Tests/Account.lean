import Vnpm.Registry.Account

namespace Tests.Account

open Vnpm Config Registry.Account

def run : IO Unit := do
  let cfg := ({} : Layers).set .user {bindings := [
    ("//host/:_auth",.text (Binary.base64 "alice:x:y".toUTF8)),
    ("//host/one/:_authToken",.text "synthetic"),
    ("//host/one/:username",.text "ignored"),("//host/one/:_password",.text "cA==")]}
  let root := profile cfg "https://host/"
  let sub := profile cfg "https://host/one/"
  let .basic "alice" "x:y" := root.method | throw (IO.userError "combined authentication")
  let called ← IO.mkRef 0
  let read := fun _ => do
    called.modify (·+1)
    pure (Json.obj [("username",.str "bob")])
  let first ← lookup root read
  let second ← lookup sub read
  let third ← lookup (profile cfg "https://host/other/") read
  let invalid ← lookup sub (fun _ => pure (Json.obj [("username",.num 3)]))
  unless first == some "alice" && second == some "bob" && third == none && invalid == none &&
      (← called.get) == 1 && !available cfg "https://another/" do
    throw (IO.userError "account scope and lookup")
  IO.println "Exact account scope, precedence and username resolution passed."

end Tests.Account
