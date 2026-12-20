import Vnpm.Registry.TwoFactor
import Vnpm.Runtime.AccountSession
import Vnpm.Runtime.AccountFile
import Vnpm.Runtime.UserInput
import Vnpm.CLI.Qr

namespace Vnpm.ProfileCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry.Profile Registry.TwoFactor

def read (cl : HttpClient.Client) (base : String) : Run Json :=
  direct cl (accountEndpoint base endpoint).request

def submit (cl : HttpClient.Client) (base : String) (data : Json) (secrets : List String)
    (allowOtp := true) : Run Json := do
  let res ← AccountSession.submit cl (accountEndpoint base endpoint) (Registry.Submit.json .post data)
    secrets allowOtp
  take (HttpClient.jsonBody cl.cfg res)

def missing (cfg : Layers) (prop : String) :=
  commandError cfg "" ("Cannot read properties of null (reading '" ++ prop ++ "')")

private def authorize (cl : HttpClient.Client) (base : String) : Run Unit := do
  let cfg := cl.cfg
  match (Registry.Account.profile cfg base).method with
  | .anonymous => throw (commandError cfg "" ("You need to be logged in to registry " ++ base ++
      " in order to enable 2fa"))
  | .bearer _ => pure ()
  | .basic name password =>
    let some target := migration cfg base name password | throw (AccountFile.problem cfg)
    let layer ← AccountFile.check cfg
    let ep := accountEndpoint base Registry.Token.endpoint
    let res ← AccountSession.submit cl ep (Registry.Submit.json .post (exchange password)) [password] false
    let body ← take (HttpClient.jsonBody cfg res)
    if body == .null then throw (missing cfg "token")
    let token := body.text "token"
    if token.isEmpty then
      throw (commandError cfg "" ("Your registry " ++ base ++ " does not seem to support bearer tokens. " ++
        "Bearer tokens are required for two-factor authentication."))
    unless ← Registry.Login.persist (cfg.flag "dry-run") (cfg.flag "offline") target
        (Ini.decode (layer.raw.getD "")) token (AccountFile.save cfg) do
      throw (AccountFile.problem cfg)

private def reject (cfg : Layers) (answer : Option Json) : Result :=
  let value := match answer with
    | none | some .null | some (.bool _) | some (.num _) => Inspect.value answer
    | some (.str "") => "''"
    | some (.obj []) => "{}"
    | some (.arr []) => "[]"
    | _ => "***"
  commandError cfg "" ("Unknown error enabling two-factor authentication. Expected otpauth URL, got: " ++ value)

private def enrollment (cl : HttpClient.Client) (base password : String) (mode : Mode)
    (challenge : Json) : Run Unit := do
  let cfg := cl.cfg
  if challenge == .null then throw (missing cfg "tfa")
  let current := challenge.get? "tfa"
  if (current.getD .null).text "mode" == mode.text then
    emit ("Two factor authentication mode changed to: " ++ mode.text)
    return
  let some (.str uri) := current | throw (reject cfg current)
  let some key := secret uri | throw (reject cfg current)
  if key == password then throw (reject cfg current)
  let symbol ← value cfg (Vnpm.Qr.make uri)
  emit ("Scan into your authenticator app:\n" ++ CLI.Qr.render symbol ++ "\n Or enter code: " ++ key)
  let code ← readOtp cfg "And an OTP code from your authenticator: "
  let hidden := [password,key,uri,code]
  let answer ← submit cl base (finalize code) hidden false
  if answer == .null then throw (missing cfg "tfa")
  let some values := codes answer hidden |
    throw (commandError cfg "E2FARECOVERY" "Invalid two-factor recovery codes")
  emit "2FA successfully enabled. Below are your recovery codes, please print these out."
  emit "You will need these to recover access to your account if you lose your authentication device."
  for v in values do emit ("\t" ++ v)

private def perform (cl : HttpClient.Client) (base : String) (p : Plan) : Run Unit := do
  let cfg := cl.cfg
  match p with
  | .disabled => emit "Two factor authentication not enabled."
  | .unchanged mode => emit ("Two factor authentication is already enabled and set to " ++ mode.text)
  | .remove =>
    let password ← UserInput.password cfg
    discard (submit cl base (turnOff password) [password])
    if cfg.flag "json" then buffered (.obj [("tfa",.bool false)])
    else if cfg.flag "parseable" then emit "tfa\tfalse"
    else emit "Two factor authentication disabled."
  | .enable mode reset =>
    authorize cl base
    log (ScriptLog.line cfg "notice" "profile" ("Enabling two factor authentication for " ++ mode.text))
    let password ← UserInput.password cfg
    let challenge ← Registry.TwoFactor.write mode reset password fun data allow =>
      submit cl base data [password] allow
    enrollment cl base password mode challenge

def twoFactor (cl : HttpClient.Client) (base : String) (desired : Option Mode) : Run Unit := do
  let cfg := cl.cfg
  unless accountSelected cfg base do throw (AccountFile.problem cfg)
  let get := fun _ => do
    let doc ← read cl base
    if desired.isNone && doc == .null then throw (missing cfg "tfa")
    pure doc
  Registry.TwoFactor.apply (cfg.flag "dry-run") (cfg.flag "offline") desired get (perform cl base)
  if cfg.flag "dry-run" then log (logLines cfg "warn" "Dry run, two-factor authentication not changed")
  else if cfg.flag "offline" then
    let failure := Registry.Http.unavailable (accountEndpoint base endpoint).request.url
    throw (commandError cfg failure.code failure.message)

end Vnpm.ProfileCommand
