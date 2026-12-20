import Vnpm.Registry.WebAuth
import Vnpm.Runtime.RegistryPrompt
import Vnpm.Runtime.AccountRequest
import Vnpm.Runtime.OpenUrl

namespace Vnpm.Runtime.WebLogin

open CLI Config Registry Http HttpClient RegistryAPI

def invalid (cfg : Layers) (status : Nat) : CLI.Result :=
  commandError cfg ("E" ++ toString status) "Invalid response from web login endpoint"

private def check (cl : Client) (req : Request) (out : Outcome) (method : String) (fallback : Bool) :
    Run (Option (Nat × Headers × Json)) := do
  let out := sensitive [] out
  if let .ok r := out then
    if fallback && WebAuth.fallback r.status then
      log (RegistryError.notice cl.cfg (← cl.forDisplay r))
      return none
  let r ← response cl req out method
  let body ← take (jsonBody cl.cfg r)
  return some (r.status,r.headers,body)

private def cancelled (cfg : Layers) : CLI.Result :=
  {commandError cfg "" "canceled" with errorCode := "ECANCELED"}

private def pause (cfg : Layers) (delay : Nat) : Run Unit := do
  let mut remaining := delay
  while remaining > 0 do
    if ← IO.checkCanceled then throw (cancelled cfg)
    IO.sleep (min remaining 100).toUInt32
    remaining := remaining - 100

def poll (cl : Client) (d : WebAuth.Dialog) (fallback : Bool) : Run (Option String) := do
  let req := WebAuth.pollRequest d
  repeat
    if ← IO.checkCanceled then throw (cancelled cl.cfg)
    let some (status,headers,body) ← check cl req (← cl.direct req) "GET" fallback | return none
    if status == 200 && body == .null then
      throw (commandError cl.cfg "" "Cannot read properties of null (reading 'token')")
    match WebAuth.step status body ((headers.lookup "retry-after").getD "") with
    | .token t => return some t
    | .invalid => throw (invalid cl.cfg status)
    | .pending ms => pause cl.cfg ms
  throw (cancelled cl.cfg)

private def opener (cfg : Layers) (d : WebAuth.Dialog) (pending : Json.Fields) (stop : IO Bool) :
    IO (Except Result String) := do
  let .ok action ← (Terminal.input "Press ENTER to open in the browser..." false stop).toBaseIO |
    return .error (commandError cfg "ETERMINAL" "Unable to read terminal input")
  if !pending.isEmpty then Script.standard ((Json.obj pending).render "  " ++ "\n")
  else if action matches .done then Script.standard "\n"
  match action with
  | .cancel =>
    unless cfg.flag "json" do Script.standard "\n"
    Script.standard "\r\n"
    return .error (cancelled cfg)
  | .line _ =>
    let out ← openURL cfg d.login "Browser unavailable. Please open the URL manually"
    if out.exitCode != 0 then return .error out
    return .ok out.stdout
  | .done => return .ok ""
  | .eof => return .error {exitCode := 1}

/-- The approval may complete without opening a local browser. Only a
    terminal and an explicit line of input may launch the user's viewer. -/
def follow (cl : Client) (d : WebAuth.Dialog) (title : String) (fallback : Bool) :
    Run (Option String) := do
  let cfg := cl.cfg
  let pending : Json.Fields := if cfg.flag "json" then [("title",.str title),("url",.str d.login)] else []
  if pending.isEmpty then emit (title ++ ":\n" ++ d.login)
  flushPending
  let viewer := cfg.set .project {}
  if cfg.get "browser" == some (.flag false) || viewer.get "browser" == some (.flag false) ||
      !(← Terminal.interactive) then
    queue pending
    return ← poll cl d fallback
  let job ← IO.asTask (prio := .dedicated) ((poll cl d fallback).run.run {})
  let openResult ← opener viewer d pending (do return (← IO.getTaskState job) matches .finished)
  if !openResult.isOk then IO.cancel job
  let answer ← IO.wait job
  let text ← take openResult
  Script.standard text
  let .ok (out,notes) := answer | throw (commandError cfg "ELOGIN" "Login status check failed")
  log notes.errors
  take out

def login (cl : Client) (target : Login.Target) : Run (Option String) := do
  let req := (accountEndpoint target.base WebAuth.endpoint).request
  let result ← cl.submitDirect target.base req (Submit.json .post (.obj []))
  let out ← match result with
    | .error e => pure (.error e)
    | .ok (some r) => pure (.ok r)
    | .ok none => throw (commandError cl.cfg "ELOGIN" "Login was not started")
  let some (status,_,body) ← check cl req out "POST" true | return none
  if body == .null then
    throw (commandError cl.cfg "" "Cannot destructure property 'doneUrl' of 'content' as it is null.")
  let some d := WebAuth.dialog target.url (body.text "loginUrl") (body.text "doneUrl") |
    throw (invalid cl.cfg status)
  follow cl d "Login at" true

end Vnpm.Runtime.WebLogin
