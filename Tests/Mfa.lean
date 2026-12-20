import Vnpm.Runtime.Mfa

namespace Tests.Mfa

open Vnpm Registry Registry.Mfa Config

def run : IO Unit := do
  let base := "https://registry.invalid/mirror/"
  let target := base ++ "-/user"
  let req : Http.Request := {url := target}
  let challenge : Http.Response := ⟨target,401,"Unauthorized",[("www-authenticate","OTP")],"{}".toUTF8,false⟩
  let cfg := Layers.set {} .user {bindings := [("registry",.text base),("otp",.text "111000")]}
  unless eligible cfg true req challenge && !eligible cfg false req challenge &&
      !(eligible cfg true req {challenge with status := 403}) && !(eligible cfg true req {challenge with url := base})
      && !(eligible cfg true req {challenge with headers := [("www-authenticate","Bearer")]}) do
    throw (IO.userError "OTP challenge gate")
  for url in ["https://registry.invalid/","https://registry.invalid/mirror-2/x",
              "https://other.invalid/mirror/x","https://registry.invalid:4430/mirror/x",
              "http://registry.invalid/mirror/x"] do
    unless !eligible cfg true {req with url} {challenge with url} do throw (IO.userError "OTP scope")
  let project := Layers.set {} .project {bindings := [("registry",.text base)]}
  unless !eligible project true req challenge do throw (IO.userError "project consent")
  let sent ← IO.mkRef (0,0)
  let ask := fun (_ : Http.Response) => do
    sent.modify fun (q,w) => (q+1,w)
    pure (some "001234")
  let send := fun (settings : Layers) => do
    sent.modify fun (q,w) => (q,w+1)
    pure (settings.string "otp")
  for key in ["dry-run","offline"] do
    let blocked := cfg.set .cli {bindings := [(key,.flag true)]}
    let denied ← Mfa.retry blocked true req "first" (some challenge) ask send
    unless denied == "first" && (← sent.get) == (0,0) do throw (IO.userError "should not prompt")
  let result ← Mfa.retry cfg true req "first" (some challenge) ask send
  unless result == "001234" && cfg.string "otp" == "111000" && (← sent.get) == (1,1) do
    throw (IO.userError "single use code")
  let hex := String.ofList (List.replicate 64 'A')
  unless clean "00 123 4" == some "001234" && clean hex == some hex &&
      ["","  ","12x","3\t4",hex ++ "0"].all (clean · |>.isNone) do throw (IO.userError "invalid input")
  IO.println "MFA challenge, credential origin, one retry and offline exclusion passed."

end Tests.Mfa
