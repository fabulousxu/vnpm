import Vnpm.Runtime.Oidc

namespace Tests.Oidc

open Vnpm Registry Oidc

def run : IO Unit := do
  let some url := Address.parse "https://example.invalid/" | throw (IO.userError "url")
  let env := [("GITHUB_ACTIONS","true"),("NPM_ID_TOKEN","id-local")]
  let some plan := prepare env url url "@s%2fp" | throw (IO.userError "valid OIDC plan")
  for bad in ["https://example.invalid:444","http://example.invalid","https://example.invalid/other/",
              "https://x.invalid/","https://example.invalid/?q=1"] do
    let some u := Address.parse bad | throw (IO.userError "test URL")
    if (prepare env url u "p").isSome || (prepare env u url "p").isSome then
      throw (IO.userError "untrusted exchange accepted")
  let get := fun (_ : Http.Request) => throw (IO.userError "unexpected CI identity request")
  let sent ← IO.mkRef (0 : Nat)
  let post := fun (r : Http.Request) => do
    sent.modify (·+1)
    unless r.headers.lookup "authorization" == some "Bearer id-local" && !r.cache &&
        r.url == "https://example.invalid/-/npm/v1/oidc/token/exchange/package/@s%2fp" do
      throw (IO.userError "invalid CI identity exchange")
    return .ok {url := r.url,status := 201,reason := "Created",headers := [],
                body := "{\"token\":\"package-local\"}".toUTF8 : Http.Response}
  let some grant ← exchange false false (some plan) [] get post | throw (IO.userError "no token")
  let key := "//example.invalid/:_authToken"
  let cfg := Config.Layers.set {} .user {bindings := [(key,.text "old")]}
  unless (install cfg (some grant)).string key == "package-local" &&
      (install cfg none).string key == "old" do throw (IO.userError "OIDC credential scope")
  for (dry,offline) in [(true,false),(false,true),(true,true)] do
    if (← exchange dry offline (some plan) [] get post).isSome then
      throw (IO.userError "exchange despite offline or dry-run")
  unless (← sent.get) == 1 && !usable "bad\nheader" && !usable "" do
    throw (IO.userError "exchange leaked or malformed credential accepted")
  IO.println "OIDC provider, authorization scope, preview and offline decisions passed."

end Tests.Oidc
