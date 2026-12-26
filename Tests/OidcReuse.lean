import Vnpm.Runtime.Oidc
import Vnpm.Commands.Config

namespace Tests.OidcReuse

open Vnpm Config Registry Oidc Runtime.HttpClient

-- test/lib/utils/oidc.js. Inputs are local values, callbacks do no network IO.
private def clientFor (cfg : Layers) : IO Client := do
  return {cfg, command := "publish", platform := ⟨"24", "linux", "x64"⟩, headers := []
          notices := ← IO.mkRef {}, proxy := {}, gitRefs := ← IO.mkRef [], nodeExe := ""}

private def key (url : Address.URL) := "//" ++ url.host ++ "/:_authToken"

private def layer (cfg : Layers) (whereFrom : Source) (k v : String) :=
  let old := cfg.atSource whereFrom
  cfg.set whereFrom {old with bindings := (k, .text v) :: old.bindings}

private def response (status : Nat) (body : Json) : Http.Outcome :=
  .ok {url := "https://fixture.invalid/", status, reason := "", headers := [], body := body.render.toUTF8}

private def assertCurrent (cl : Client) (target : Address.URL) (expected : Option String) : IO Unit := do
  let req := cl.prepare {url := target.origin ++ "/package"}
  unless cl.cfg.get (key target) == expected.map Value.text &&
      req.headers.lookup "authorization" == expected.map ("Bearer " ++ ·) do
    throw (IO.userError "operation used the wrong source")

private def gitlab : Environment := [("GITLAB_CI","true"),("NPM_ID_TOKEN","fixture-id")]

/-- Both publish and dist-tag call Client.acquire. Check the effective
    configuration inside the callback as well as after the exchange. -/
private def runStep (prior : Client) (url : Address.URL) (before : Option String)
    (env : Environment) (out : Http.Outcome) (calls : List String) : IO Client := do
  let seen ← IO.mkRef []
  let (current, _) ← prior.acquire fun clean => do
    assertCurrent clean url before
    unless clean.temporary.isNone do throw (IO.userError "previous grant is still pending")
    let get := fun (_ : Http.Request) => do
      seen.modify (· ++ ["get"])
      return response 500 (.obj [])
    let post := fun (req : Http.Request) => do
      assertCurrent clean url before
      unless req.headers.lookup "authorization" == some "Bearer fixture-id" do
        throw (IO.userError "exchange did not use the current identity")
      seen.modify (· ++ ["post"])
      return out
    exchange false false (prepare env url url "demo") [] get post
  unless (← seen.get) == calls do throw (IO.userError "wrong exchange call order")
  return current

private def success (cl : Client) (url : Address.URL) (before : Option String) (new : String) :
    IO Client := do
  let now ← runStep cl url before gitlab (response 201 (.obj [("token",.str new)])) ["post"]
  assertCurrent now url (some new)
  unless now.cfg.read .cli (key url) == some (.text new) do
    throw (IO.userError "exchange did not install a temporary override")
  return now

-- #1–6. Failure or skip must reveal the original user source.
def restores (url : Address.URL) : IO Unit := do
  let base ← clientFor (layer {} .user (key url) "fallback")
  let failed := response 500 (.obj [])
  let github := [("GITHUB_ACTIONS","true"),("ACTIONS_ID_TOKEN_REQUEST_TOKEN","fixture")]
  let endpoint := ("ACTIONS_ID_TOKEN_REQUEST_URL","https://fixture.invalid/id")
  for (env,out,calls) in [(gitlab,failed,["post"]), (gitlab,response 201 (.obj []),["post"]),
      ([("GITLAB_CI","true")],failed,[]), ([],failed,[]), (github,failed,[]),
      (endpoint :: github,failed,["get"])] do
    let first ← success base url (some "fallback") "temporary"
    unless first.cfg.read .user (key url) == some (.text "fallback") do
      throw (IO.userError "user source overwritten")
    let next ← runStep first url (some "fallback") env out calls
    assertCurrent next url (some "fallback")
    unless next.temporary.isNone && (next.cfg.read .cli (key url)).isNone &&
        next.cfg.read .user (key url) == some (.text "fallback") do
      throw (IO.userError "missing fallback or stale override")

-- #7–12. Reuse the returned client, including with no configured fallback.
def sources (url : Address.URL) : IO Unit := do
  for src in [some Source.user, some .global, some .project, some .env, some .cli, none] do
    let cfg := (src.map fun s => layer {} s (key url) "fallback").getD {}
    let base ← clientFor cfg
    let expected := src.map fun _ => "fallback"
    let first ← success base url expected "temporary"
    let next ← runStep first url expected gitlab (response 200 (.obj [])) ["post"]
    assertCurrent next url expected
    for source in priority do
      unless (next.cfg.atSource source).bindings == (cfg.atSource source).bindings do
        throw (IO.userError "source contents changed across consecutive calls")
    unless next.temporary.isNone do throw (IO.userError "unused override metadata")

-- #13–17, #19–20. Multiple successes, switching registry, new config
-- and independently replaced user, request and CLI values.
def changes (url other : Address.URL) : IO Unit := do
  let cfg := layer (layer {} .user (key url) "fallback") .user (key other) "other"
  let base ← clientFor cfg
  let first ← success base url (some "fallback") "first"
  let second ← success first url (some "fallback") "second"
  let empty := response 200 (.obj [])
  let third ← runStep second url (some "fallback") gitlab empty ["post"]
  assertCurrent third url (some "fallback")
  let switched ← success first other (some "other") "next"
  assertCurrent switched url (some "fallback")
  let back ← runStep switched url (some "fallback") gitlab empty ["post"]
  assertCurrent back other (some "other")
  let replaced := layer first.cfg .user (key url) "updated-user"
  let changed := layer replaced .cli (key url) "updated-request"
  let actual ← runStep {first with cfg := changed} url (some "updated-request") gitlab empty ["post"]
  unless actual.cfg.read .user (key url) == some (.text "updated-user") &&
      (actual.cfg.atSource .cli).bindings == [(key url, .text "updated-request")] do
    throw (IO.userError "explicit changes reverted")
  let runtime := first.cfg.set .cli {bindings := [(key url,.text "independent")]}
  let updated ← runStep {first with cfg := runtime} url (some "independent") gitlab empty ["post"]
  assertCurrent updated url (some "independent")
  let fresh ← runStep {first with cfg := {}} url none [] empty []
  assertCurrent fresh url none
  let pkg := {base with cfg := layer cfg .cli (key url) "request-only"}
  let current ← success pkg url (some "request-only") "new"
  assertCurrent (current.withToken none) url (some "request-only")
  let next ← runStep base url (some "fallback") gitlab empty ["post"]
  assertCurrent next url (some "fallback")

-- #18. Use the real config command to write all three files, then check bytes.
def saves (url : Address.URL) : IO Unit := IO.FS.withTempDir fun dir => do
  let ctx : Context := {
    cwd := dir.toString, home := dir.toString, appRoot := dir.toString,
    nodeExe := "node", env := []}
  let sources := [Source.user, .project, .global]
  let mut cfg : Layers := {}
  for src in sources do
    let path := dir / (src.label ++ ".npmrc")
    let text := src.label ++ "-fallback"
    let raw := key url ++ "=" ++ text ++ "\n"
    IO.FS.writeFile path raw
    cfg := cfg.set src {path := some path.toString, raw := some raw, bindings := [(key url, .text text)]}
  let first ← success (← clientFor cfg) url (some "project-fallback") "temporary"
  for src in Source.cli :: sources do
    let current := layer first.cfg .cli "location" src.label
    let loaded : Runtime.Loaded := {ctx, config := current, paths := ⟨ctx.cwd,ctx.cwd⟩}
    let result ← ConfigCommand.mutate loaded (.set [("tag", "next")])
    if src == .cli then
      unless result.exitCode == 1 && result.stderr.contains "invalid config location param: cli" do
        throw (IO.userError "CLI source accepted as a writable config")
    else
      let path := dir / (src.label ++ ".npmrc")
      let expected := key url ++ "=" ++ src.label ++ "-fallback\ntag=next\n"
      unless result.exitCode == 0 && (← IO.FS.readFile path) == expected do
        throw (IO.userError s!"unexpected {src.label} file contents")

def run : IO Unit := do
  let some url := Address.parse "https://fixture.invalid/" | throw (IO.userError "first registry")
  let some other := Address.parse "https://other.invalid/" | throw (IO.userError "second registry")
  restores url
  sources url
  changes url other
  saves url
  IO.println "Package-scoped exchange, configuration reuse and three saved sources passed."

end Tests.OidcReuse
