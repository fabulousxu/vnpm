import Vnpm.Runtime.Mfa

namespace Vnpm.Runtime.AccountSession

open CLI Config Registry Http RegistryAPI HttpClient

/-- Private account endpoints must not be selected by a project. -/
def permitted (cfg : Layers) (base : String) : Bool :=
  (cfg.set .project {}).string "registry" == base && !base.contains '#' && !base.contains '?' &&
    (Address.parse base).any fun target =>
      Oidc.secure target && Mfa.trusted cfg target && !target.path.contains '%'

def baseFor (cfg : Layers) : Run String := do
  let base := cfg.string "registry"
  if !(permitted cfg base) then
    throw (commandError cfg "EAUTHREGISTRY" "A secure user-selected registry is required.")
  return base

private def mask (secrets : List String) (out : Submit.Result) : Submit.Result :=
  match out with
  | .ok (some r) => (sensitive secrets (.ok r)).map some
  | .ok none => .ok none
  | .error e => .error {e with message := conceal secrets e.message}

/-- A failed authenticated request may contain a credential both in the
    URL and in the registry response. Hide it before rendering any output. -/
def submit (cl : Client) (ep : Endpoint) (op : Submit.Change) (secrets : List String)
    (allowOtp := true) (privatePath := false) : Run Response := do
  let req := ep.request
  let send : Layers → Run Submit.Result := fun (cfg : Layers) => do
    let result ← Client.submitDirect {cl with cfg} ep.base req op
    pure (mask secrets result)
  let first ← send cl.cfg
  let res ← if allowOtp then
      Mfa.retry cl.cfg (← Terminal.interactive) req first first.toOption.join (challenge cl) send
    else pure first
  let result : Outcome ← match res with
    | .ok (some r) => pure (.ok (if privatePath then {r with url := conceal secrets r.url} else r))
    | .ok none => throw (commandError cl.cfg "EAUTH" "No account change was submitted.")
    | .error e => pure (.error e)
  response cl req result op.method.text

end Vnpm.Runtime.AccountSession
