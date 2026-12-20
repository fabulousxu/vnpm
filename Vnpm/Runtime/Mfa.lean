import Vnpm.Registry.WebMfa
import Vnpm.Runtime.WebLogin
import Vnpm.Runtime.AccountRequest
import Vnpm.Runtime.RegistryPrompt

namespace Vnpm.Runtime.RegistryAPI

open Registry Http HttpClient CLI Config

def otpPrompt := "This operation requires a one-time password.\nEnter OTP: "

def readOtp (cfg : Layers) (message := otpPrompt) : Run String := do
  let mut prior := ""
  repeat
    let hint := if prior.isEmpty then "" else "(" ++ prior ++ ") "
    let line ← prompt cfg (message ++ hint)
    if !line.isEmpty then prior := line
    if let some code := Mfa.clean prior then return code
  throw (commandError cfg "EOTP" "Invalid one-time password")

def challenge (cl : Client) (r : Response) : Run (Option String) := do
  let body := r.json.getD .null
  if Package.Update.truthy (body.get "authUrl") && Package.Update.truthy (body.get "doneUrl") then
    let some d := WebMfa.dialog cl.cfg r | return none
    log (RegistryError.notice cl.cfg r)
    return ← WebLogin.follow cl d "Authenticate your account at" false
  log (RegistryError.notice cl.cfg r)
  return some (← readOtp cl.cfg)

abbrev Session := ExceptT Layers Run

/-- A multi-request transaction must restart from a fresh read on the
    first challenge. It cannot issue a second prompt in the same session. -/
def restart (enabled : Bool) (cl : Client) (req : Request) (r : Response) : Session Unit := do
  if !enabled then return
  let next ← liftM (Mfa.retry cl.cfg (← Terminal.interactive) req none (some r) (challenge cl)
    (fun cfg => pure (some cfg)))
  if let some cfg := next then throw cfg

def once {α : Type} (cl : Client) (allow : Bool) (work : Client → Bool → Session α) : Run α := do
  match ← (work cl allow).run with
  | .ok answer => return answer
  | .error cfg =>
    let .ok answer ← (work {cl with cfg} false).run |
      throw (commandError cl.cfg "EOTP" "Too many authentication challenges")
    return answer

def otpRead (cl : Client) (req : Request) (privateRead := false) : Run Response := do
  let send := fun (c : Client) => if privateRead then c.direct req else c.fetch req
  let first ← send cl
  let res ← Mfa.retry cl.cfg (← Terminal.interactive) req first first.toOption (challenge cl)
    (fun cfg => send {cl with cfg})
  response cl req res

def otpSubmit (cl : Client) (ep : Endpoint) (op : Submit.Change) (strict := true) :
    Run Submit.Result := do
  let req := ep.request
  let first ← if strict then cl.submitDirect ep.base req op else cl.submit ep.base req op
  Mfa.retry cl.cfg (← Terminal.interactive) req first first.toOption.join (challenge cl)
    (fun cfg => Client.submitDirect {cl with cfg} ep.base req op)

def write (cl : Client) (ep : Endpoint) (op : Submit.Change) (strict := false) (allowOtp := true) :
    Run (Option Response) := do
  let out ← if allowOtp then otpSubmit cl ep op strict else if strict then cl.submitDirect ep.base ep.request op
    else cl.submit ep.base ep.request op
  let res ← match out with
    | .ok none => return none
    | .ok (some r) => pure (.ok r)
    | .error e => pure (.error e)
  return some (← response cl ep.request res op.method.text)

end Vnpm.Runtime.RegistryAPI
