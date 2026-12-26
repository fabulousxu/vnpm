import Vnpm.Registry.Http
import Vnpm.Registry.WebMfa
import Vnpm.CLI.ScriptLog
import Vnpm.CLI.ErrorMessage
import Vnpm.Package.Update

namespace Vnpm.CLI.RegistryError

open Config Registry.Http

def notice (cfg : Layers) (response : Response) : String :=
  if response.cached || (response.headers.lookup "x-local-cache").isSome then "" else
    ((response.headers.lookup "npm-notice").map (ScriptLog.line cfg "notice" "" ·)).getD ""

def describe (cfg : Layers) (code summary : String) (detail := "") (label := "")
    (rendered : Option String := none) : Result :=
  let header := if code.isEmpty then "" else ScriptLog.line cfg "error" "code" code
  let text := rendered.getD (summary ++ if detail.isEmpty then "" else "\n" ++ detail)
  {exitCode := 1, stderr := header ++ ScriptLog.line cfg "error" label text ++ exitLog cfg,
   stdout := if cfg.flag "json" then jsonError code summary detail else ""}

def missingDetail (id : String) : String :=
  ErrorMessage.block (ErrorMessage.missingRows id)

def missing (cfg : Layers) (summary id : String) : Result := Id.run do
  let detail := missingDetail id
  if detail.isEmpty then return describe cfg "E404" summary "" "404"
  return describe cfg "E404" summary detail "404" (some (summary ++ "\n\n " ++ detail))

def challenge (cfg : Layers) (raw text fallback : String) : Result := Id.run do
  let methods := (raw.splitOn ",").map (·.trimAscii.toString.toLower)
  if methods.contains "ipaddress" then
    return commandError cfg "EAUTHIP" "Login is not allowed from your IP address"
  if methods.contains "otp" || (raw.isEmpty && text.contains "one-time pass") then
    let summary := "This operation requires a one-time password from your authenticator."
    let detail := "You can provide a one-time password by passing --otp=<code> to the command you ran.\n" ++
      "If you already provided a one-time password then it is likely that you either typoed it, or it timed out. Please try again."
    return describe cfg "EOTP" summary detail
  let values := raw.splitToList (fun c => c == ',' || c.isWhitespace)
  let login := "To correct this please try logging in again with:\n  npm login"
  if values.contains "Bearer" then
    return describe cfg "E401" "Unable to authenticate, your authentication token seems to be invalid." login
  if values.contains "Basic" then
    let detail := "If you were trying to login, change your password, create an authentication token or enable two-factor authentication " ++
      "then that means you likely typed your password in incorrectly.\nPlease try again, or recover your password at:\n" ++
      "  https://www.npmjs.com/forgot\n\nIf you were doing some other operation then your saved credentials are probably out of date.\n" ++ login
    return describe cfg "E401" "Incorrect or missing password." detail
  if raw.isEmpty then return commandError cfg "E401" fallback
  return commandError cfg "E401" ("Unable to authenticate, need: " ++ raw)

def explanation (res : Response) : String := Id.run do
  let some body := res.json | return ""
  match body with
  | .obj _ | .arr _ =>
    for k in ["error", "message"] do
      if Package.Update.truthy (body.get k) then return " - " ++ Inspect.asString (body.get k)
    return if body.render == "{}" then "" else " - " ++ body.render
  | _ => return ""

def messageFor (r : Response) (method := "GET") :=
  redact (r.reason ++ " - " ++ method ++ " " ++ r.url ++ explanation r)

/-- Commands such as doctor handle the registry exception directly, before
    the top-level CLI has replaced authentication errors with login advice. -/
structure Cause where
  name : String
  code : String
  message : String
  deriving Repr

def cause (r : Response) (method := "GET") : Cause := Id.run do
  let code := "E" ++ toString r.status
  if r.status == 401 then
    let raw := (r.headers.lookup "www-authenticate").getD ""
    let methods := (raw.splitOn ",").map (·.trimAscii.toString.toLower)
    if methods.contains "ipaddress" then
      return ⟨"HttpErrorAuthIPAddress", "EAUTHIP", "Login is not allowed from your IP address"⟩
    if methods.contains "otp" || (raw.isEmpty && r.text.contains "one-time pass") then
      return ⟨"HttpErrorAuthOTP", "EOTP", "OTP required for authentication"⟩
    if !raw.isEmpty then return ⟨"HttpErrorAuthUnknown", code, "Unable to authenticate, need: " ++ raw⟩
  return ⟨"HttpErrorGeneral", code, toString r.status ++ " " ++ messageFor r method⟩

def webChallenge (cfg : Layers) (d : Registry.WebAuth.Dialog) : Result := Id.run do
  let summary := "This operation requires a one-time password."
  let page := redact d.login
  let done := redact d.poll.format
  let detail := "Open this URL in your browser to authenticate:\n  " ++ page ++
    "\n\nAfter authenticating, your token can be retrieved from:\n  " ++ done
  let result := describe cfg "EOTP" summary detail
  unless cfg.flag "json" do return result
  let error := Json.obj [("code",.str "EOTP"),("summary",.str summary),("detail",.str detail),
    ("authUrl",.str page),("doneUrl",.str done)]
  return {result with stdout := (Json.obj [("error",error)]).render "  " ++ "\n"}

def responseError (cfg : Layers) (r : Response) (id : String := "") (method := "GET") : Result := Id.run do
  let message := messageFor r method
  let full := toString r.status ++ " " ++ message
  match r.status with
  | 401 =>
    if let some d := Registry.WebMfa.dialog cfg r then return webChallenge cfg d
    return challenge cfg ((r.headers.lookup "www-authenticate").getD "") r.text full
  | 403 =>
    let m := ErrorMessage.format {} (.obj [("code", .str "E403"), ("message", .str full)])
    return describe cfg "E403" full (ErrorMessage.block m.detail) "403"
  | 404 => return missing cfg message id
  | _ => return commandError cfg ("E" ++ toString r.status) full

def lookupFailure (cfg : Layers) (err : Failure) : Result :=
  let message := ErrorMessage.format {} (.obj [("code", .str err.code), ("message", .str err.message)])
  let summary := ErrorMessage.block message.summary
  let detail := ErrorMessage.block message.detail
  let log := ScriptLog.line cfg "error"
  let stderr := log "code" err.code ++ log "syscall" "getaddrinfo" ++ log "errno" err.code ++
    String.join (message.lines.map fun (title, text) => log title text) ++ exitLog cfg
  {exitCode := 1, errorCode := err.code, stderr,
   stdout := if cfg.flag "json" then jsonError err.code summary detail else ""}

def check (cfg : Layers) (req : Request) (result : Outcome) (method := "GET") : Except Result Response :=
  match result with
  | .error err =>
    if err.code == "ENOTFOUND" then .error (lookupFailure cfg err)
    else if ["EINVALIDREDIRECT", "EMAXREDIRECT", "DEPTH_ZERO_SELF_SIGNED_CERT"].contains err.code then
      let stderr := ScriptLog.line cfg "error" "code" err.code ++ ScriptLog.line cfg "error" "errno" err.code ++
        logLines cfg "error" err.message ++ exitLog cfg
      .error {exitCode := 1, stdout := if cfg.flag "json" then jsonError err.code err.message else "", stderr}
    else .error (commandError cfg err.code err.message)
  | .ok r =>
    if r.status < 400 then .ok r
    else
      let err := responseError cfg r req.packageId method
      .error {err with stderr := notice cfg r ++ err.stderr}

end Vnpm.CLI.RegistryError
