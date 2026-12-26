import Vnpm.Runtime.Oidc
import Vnpm.Registry.ReleaseCheck
import Vnpm.Runtime.Identity

namespace Tests.Oidc

open Vnpm Registry Oidc

private def actions : Config.Environment := [
  ("GITHUB_ACTIONS","true"), ("ACTIONS_ID_TOKEN_REQUEST_URL","https://ci.invalid/identity"),
  ("ACTIONS_ID_TOKEN_REQUEST_TOKEN","fixture-only")]

private def reply (status : Nat) (doc : Json) : Http.Outcome :=
  .ok {url := "https://example.invalid/",status,reason := "",headers := [],body := doc.render.toUTF8}

private def rendered (level : String) (note : Diagnostic) :=
  let cfg := Config.Layers.set {} .cli {bindings := [("loglevel",.text level)]}
  CLI.Trace.terminal cfg (Runtime.HttpClient.oidcEvent note)

/-- test/lib/commands/publish.js: missing CI inputs and both fallback stages.
    Exercise the observer on the same request path used by publication. -/
def diagnostics (url : Address.URL) : IO Unit := do
  let permission := "Skipped because incorrect permissions for id-token within GitHub workflow"
  let missing := "Skipped because no id_token available"
  for (env,level,expected) in [
      (("ACTIONS_ID_TOKEN_REQUEST_URL","")::actions,"silly",permission),
      (("ACTIONS_ID_TOKEN_REQUEST_TOKEN","")::actions,"silly",permission),
      ([("GITLAB_CI","1"),("NPM_ID_TOKEN","")],"silly",missing),
      ([("CIRCLECI","1"),("NPM_ID_TOKEN","")],"silly",missing),
      (("ACTIONS_ID_TOKEN_REQUEST_URL","//example.invalid")::actions,
        "verbose","Failure with message: Invalid URL")] do
    let some note := skipped env | throw (IO.userError "missing CI skip diagnostic")
    unless (prepare env url url "p").isNone &&
        rendered level note == "npm " ++ level ++ " oidc " ++ expected ++ "\n" &&
        rendered (if level == "silly" then "verbose" else "notice") note == "" do
      throw (IO.userError "unexpected CI skip behavior")
  for env in [[],actions,("CI","false")::actions,[("GITHUB_ACTIONS","1"),("NPM_ID_TOKEN","local")]] do
    if (skipped env).isSome then throw (IO.userError "spurious CI skip diagnostic")
  let some plan := prepare actions url url "p" | throw (IO.userError "fallback plan")
  let fallback := Config.Layers.set {} .user {bindings := [(plan.key,.text "fixture-local")]}
  let identity := reply 200 (.obj [("value",.str "synthetic")])
  let failed := "Failed token exchange request with body message: "
  for (first,second,expected) in [
      (reply 500 (.obj []),none,"Failed to fetch id_token from GitHub: received an invalid response"),
      (reply 200 (.obj [("value",.null)]),none,"Failed to fetch id_token from GitHub: missing value"),
      (identity,some (reply 500 (.obj [("message",.str "oidc token exchange failed")])),
        failed ++ "oidc token exchange failed"),
      (identity,some (reply 500 (.obj [("message",.str "private fixture\nother line")])),
        failed ++ "oidc token exchange failed"),
      (identity,some (reply 500 (.obj [])),failed ++ "Unknown error"),
      (identity,some (reply 200 (.obj [("token",.null)])),
        "Failed because token exchange was missing the token in the response body")] do
    let steps ← IO.mkRef #[]
    let get := fun (_ : Http.Request) => do steps.modify (·.push "get"); pure first
    let post := fun (_ : Http.Request) => do
      steps.modify (·.push "post")
      let some out := second | throw (IO.userError "exchange after failed identity")
      pure out
    let notify := fun note => do
      unless rendered "notice" note == "" do throw (IO.userError "noisy fallback")
      steps.modify (·.push (rendered "verbose" note))
    let result ← exchange false false (some plan) [] get post notify
    let order := if second.isSome then #["get","post"] else #["get"]
    unless result.isNone && (install fallback result).string plan.key == "fixture-local" &&
        (← steps.get) == order.push ("npm verbose oidc " ++ expected ++ "\n") do
      throw (IO.userError "incorrect fallback, order, or disclosure in diagnostic")

/-- publish.js shares one instance across three operations. The base layer
    survives, while only the current request sees the package's grant. -/
def workflow (url : Address.URL) : IO Unit := do
  let cfg : Config.Layers := {}
  let base := url.origin ++ "/"
  let key := "//" ++ url.host ++ "/:_authToken"
  let count ← IO.mkRef (0 : Nat)
  let get := fun (r : Http.Request) => do
    unless r.url == "https://ci.invalid/identity?audience=npm%3Aexample.invalid" do
      throw (IO.userError "workflow audience")
    count.modify (·+1)
    return reply 200 (.obj [("value",.str "synthetic")])
  for (name,expected) in [("workflow-one",some "first"),("workflow-two",none),
                          ("workflow-three",some "third")] do
    let some plan := prepare actions url url name | throw (IO.userError "workflow plan")
    let post := fun (r : Http.Request) => do
      unless r.url == base ++ "-/npm/v1/oidc/token/exchange/package/" ++ name &&
          r.headers.lookup "authorization" == some "Bearer synthetic" do
        throw (IO.userError "workflow exchange target")
      match expected with
      | some token => pure (reply 201 (.obj [("token",.str token)]))
      | none => pure (reply 404 (.obj [("message",.str "No trusted publisher configured")]))
    let result ← exchange false false (some plan) [] get post
    let current := install cfg result
    unless (cfg.get key).isNone && (current.read .cli key) == expected.map Config.Value.text &&
        (Credentials.headers current url).lookup "authorization" == expected.map ("Bearer " ++ ·) &&
        ReleaseCheck.hasAuth current base == expected.isSome do
      throw (IO.userError "stale grant retained between operations")
    if expected.isNone then
      let failure := Runtime.RegistryAPI.needAuth current
      unless failure.errorCode == "ENEEDAUTH" && failure.exitCode == 1 && failure.stdout.isEmpty do
        throw (IO.userError "failed operation must require authorization")
  unless (← count.get) == 3 do throw (IO.userError "workflow reused identity")

def run : IO Unit := do
  let some url := Address.parse "https://example.invalid/" | throw (IO.userError "url")
  diagnostics url
  workflow url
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
