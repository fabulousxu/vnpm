import Vnpm.Registry.TokenCreate
import Vnpm.Runtime.AccountSession

namespace Tests.Token

open Vnpm Config Registry.Token

def run : IO Unit := do
  let base := "https://registry.invalid/private/"
  let url := initial base
  unless nextPage base (url ++ "?page=2") == some (url ++ "?page=2") &&
      nextPage base (endpoint ++ "?after=a%2Bb") == some (url ++ "?after=a%2Bb") do
    throw (IO.userError "token collection cursor")
  for raw in ["https://elsewhere.invalid/private/" ++ endpoint,"/other",endpoint ++ "/../other",
              "http://registry.invalid/private" ++ endpoint,url ++ "#page",url ++ "/1"] do
    if (nextPage base raw).isSome then throw (IO.userError "other token collection")
  let ts : List Record := [⟨"abcdef111","first"⟩,⟨"abcdef22","second"⟩,⟨"tiny",""⟩]
  unless short "abcdef111" (ts.tail.map (·.key)) == "abcdef1" &&
      short "abc" [] == "abc" && short "abcdefgh" ["abcdefgh"] == "abcdefgh" &&
      short "abcdefgh" ["abcdef"] == "abcdefg" do throw (IO.userError "token prefixes")
  let sent ← IO.mkRef ([] : List String)
  let send := fun (t : Target) => sent.modify (· ++ [t.value])
  for invalid in ["","ab","unknown","first/../sibling"] do
    let out ← revoke false false ts ["t",invalid] send
    if out.isOk then throw (IO.userError "failed batch should not be authorized")
  for bad in [".","..","bad/id","query?","x#y","slash%2Ftail","é"] do
    if (resolve [⟨bad,""⟩] bad).isOk then throw (IO.userError "unsafe token key")
  discard (revoke false true ts ["t"] send)
  discard (revoke true false ts ["abcdef1"] send)
  unless (← sent.get).isEmpty do throw (IO.userError "revocation before complete plan")
  let ok ← revoke false false ts ["t","abcdef1","second"] send
  unless ok.isOk && (← sent.get) == ["tiny","abcdef111","second"] do throw (IO.userError "ordered revocation")
  let entries := [("name",Value.text "daily"),("bypass-2fa",.flag true),("packages-all",.flag true),
    ("packages-and-scopes-permission",.text "read-write-stage-only"),("expires",.number ⟨129,1⟩)]
  let cfg := Layers.set {} .user {bindings := entries}
  let .ok cidrs := Cidr.validate ["127.0.0.1/32, 10.0.0.0/8"] | throw (IO.userError "v4 CIDR")
  unless cidrs == ["127.0.0.1/32","10.0.0.0/8"] && !Create.grantsPublish cfg do
    throw (IO.userError "CIDR order and stage-only permission")
  for bad in ["::1/128","::ffff:127.0.0.1/128","1.2.3.4/00","1.2.3.256/8","02.0.0.0/1"] do
    if (Cidr.validate [bad]).isOk then throw (IO.userError "unsupported CIDR")
  let calls ← IO.mkRef (0,0)
  let ask := fun (_ : Unit) => do
    calls.modify fun (a,b) => (a+1,b)
    pure "secret"
  let submit := fun (_ : String) (doc : Json) => do
    calls.modify fun (a,b) => (a,b+1)
    pure doc
  let foreign := cfg.set .project {bindings := [("packages-and-scopes-permission",.text "read-write")]}
  for c in [cfg.set .cli {bindings := [("offline",.flag true)]},
            cfg.set .cli {bindings := [("dry-run",.flag true)]},foreign] do
    if (← Create.request c cidrs ask submit).isSome then throw (IO.userError "untrusted token request")
  let some body ← Create.request cfg cidrs ask submit | throw (IO.userError "token request missing")
  unless (← calls.get) == (1,1) && body.get "expires" == .num 12 && body.text "password" == "secret" &&
      body.get "bypass_2fa" == .bool true && body.get "packages_all" == .bool true &&
      body.text "packages_and_scopes_permission" == "read-write-stage-only" &&
      body.get "cidr_whitelist" == .arr (cidrs.map Json.str) do throw (IO.userError "token request body")
  IO.println "Token IDs, private pagination, complete revocation plans, CIDR and scoped creation passed."

end Tests.Token
