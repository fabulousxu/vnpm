import Vnpm.Runtime.Mfa
import Vnpm.Runtime.WebLogin
import Vnpm.Runtime.AccountFile
import Vnpm.Runtime.UserInput
import Vnpm.Runtime.Stamp

namespace Vnpm.LoginCommand

open Config CLI Vnpm.Runtime RegistryAPI Registry Http HttpClient

private def legacyResponse (cl : Client) (allow : Bool) (ep : Endpoint) (name password : String)
    (body : Option Json) (initial := false) : RegistryAPI.Session (Option Json) := do
  let req := ep.request
  let result ← match body with
    | none => cl.direct req
    | some data => do
      match ← cl.submitDirect ep.base req (Submit.json .put data) with
      | .ok none => pure (.error ⟨"ELOGIN","Login was not submitted"⟩)
      | .ok (some r) => pure (.ok r)
      | .error err => pure (.error err)
  let encoded := Binary.base64 (name ++ ":" ++ password).toUTF8
  let result := sensitive [encoded,password] result
  if let .ok r := result then
    restart allow cl req r
    if initial && r.status == 409 then
      log (RegistryError.notice cl.cfg (← cl.forDisplay r))
      return none
    if initial && r.status == 400 then
      log (RegistryError.notice cl.cfg (← cl.forDisplay r))
      liftM (throw (commandError cl.cfg "E400" s!"There is no user with the username \"{name}\".") : Run Unit)
  let r ← response cl req result (if body.isSome then "PUT" else "GET")
  return some (← liftM (take (jsonBody cl.cfg r)))

def couch (t : Login.Target) (name password : String) (cl : Client) (allow : Bool) :
    RegistryAPI.Session Json := do
  let stamp ← nowISO
  let ep := accountEndpoint t.base (Login.path name)
  let first ← legacyResponse cl allow ep name password (some (Login.couch name password stamp)) true
  if let some credentials := first then return credentials
  let failure := commandError cl.cfg "ELOGIN" "Invalid account identity or revision"
  let get := {ep with path := ep.path ++ "?write=true"}
  let some old ← legacyResponse cl allow get name password none | return ← liftM (throw failure : Run Json)
  let some rev := Login.revision name old | return ← liftM (throw failure : Run Json)
  let update := {ep with path := ep.path ++ "/-rev/" ++ rev}
  let some url := Address.parse update.request.url | return ← liftM (throw failure : Run Json)
  let authorized := {cl with cfg := Login.basic cl.cfg url name password}
  let body := Login.merge name password stamp old
  let some credentials ← legacyResponse authorized allow update name password (some body) |
    return ← liftM (throw failure : Run Json)
  return credentials

private def legacy (cl : Client) (t : Login.Target) : Run String := do
  let cfg := cl.cfg
  let previous := Account.atScope (cfg.set .project {}) t.key
  let (user,secret) := match previous.method with
    | .basic name password => (name,password)
    | _ => ("","")
  let username ← UserInput.askUser cfg user
  let password ← UserInput.password cfg "Password: " secret
  let credentials ← RegistryAPI.once cl true (couch t username password)
  if credentials == .null then throw (commandError cfg "" "Cannot set properties of null (setting 'username')")
  let token := credentials.text "token"
  if token.isEmpty then throw (commandError cfg "" "No credentials to set.")
  return token

def execute (loaded : Loaded) : Run Result := do
  let cfg := loaded.config
  let dry := cfg.flag "dry-run"
  let offline := cfg.flag "offline"
  log (ScriptLog.line cfg "notice" "" ("Log in on " ++ redact (Login.registry cfg)))
  if dry then
    log (logLines cfg "warn" "Dry run, no credentials requested or saved")
    return {}
  if offline then throw (commandError cfg "ENOTCACHED" "Login requires an online registry")
  let some t := Login.target cfg |
    throw (commandError cfg "ELOGINUNSAFE" "A secure and unambiguous registry scope is required for login")
  let layer ← AccountFile.check cfg
  let cl ← start loaded "login"
  let token ← if cfg.string "auth-type" == "web" && (cfg.string "otp").isEmpty then
      WebLogin.login cl t
    else pure none
  let token ← match token with
    | some token => pure token
    | none => legacy cl t
  unless ← Login.persist dry offline t (Ini.decode (layer.raw.getD "")) token (AccountFile.save cfg) do
    throw (commandError cfg "ELOGIN" "Invalid login credentials")
  return .output (redact t.message)

def run (loaded : Loaded) : IO Result := RegistryAPI.run (execute loaded)

end Vnpm.LoginCommand
