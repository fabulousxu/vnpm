import Vnpm.Runtime.Mfa

namespace Tests.Mfa

open Vnpm Registry Registry.Mfa Config

-- test/lib/utils/auth.js "does not prompt for non-otp errors".
def ordinaryFailure : IO Unit := do
  let cfg := Layers.set {} .user {bindings := [("registry",.text "https://registry.invalid/")]}
  let req : Http.Request := {url := "https://registry.invalid/fixture"}
  let first : Http.Outcome := .error ⟨"", "nope"⟩
  let ask := fun (_ : Http.Response) => throw (IO.userError "unexpected prompt")
  let send := fun (_ : Layers) => throw (IO.userError "unexpected retry")
  let .error err ← Mfa.retry (m := IO) cfg true req first first.toOption ask send |
    throw (IO.userError "transport failure disappeared")
  unless err == ⟨"", "nope"⟩ do throw (IO.userError "transport failure changed")
  let cl : Runtime.HttpClient.Client := {
    cfg, command := "publish", platform := ⟨"24","linux","x64"⟩, headers := []
    notices := ← IO.mkRef {}, proxy := {}, gitRefs := ← IO.mkRef [], nodeExe := ""}
  let failure : CLI.Result := {exitCode := 1, stderr := "nope"}
  let calls ← IO.mkRef (0 : Nat)
  let work := Runtime.RegistryAPI.once (α := Unit) cl true fun _ _ => do
    calls.modify (·+1)
    liftM (throw failure : Runtime.RegistryAPI.Run Unit)
  let (.error actual, out) ← work.run.run {} | throw (IO.userError "ordinary failure disappeared")
  unless actual == failure && (← calls.get) == 1 && out.errors.isEmpty &&
      out.text.isEmpty && out.queued.isEmpty do
    throw (IO.userError "ordinary failure retried, logged or rewritten")

def run : IO Unit := do
  ordinaryFailure
  for n in (List.range 261 ++ [511, 65535, 4294967295]) do
    let expected : Runtime.Terminal.Event :=
      if n == 257 then .timeout else if n == 4 || n == 256 then .eof
      else if n > 257 then .failure
      else if n == 127 || n == 8 then .erase false
      else if n == 21 then .erase true
      else if n == 10 || n == 13 then .newline
      else if n < 32 then .cancel
      else .append n.toUInt8
    unless Runtime.Terminal.event n.toUInt32 == expected do throw (IO.userError "terminal code")
  let base := "https://registry.invalid/mirror/"
  let target := base ++ "-/user"
  let req : Http.Request := {url := target}
  let challenge : Http.Response := ⟨target,401,"Unauthorized",[("www-authenticate","OTP")],"{}".toUTF8,false,1⟩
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
