import Vnpm.Runtime.Identity

namespace Vnpm.Runtime.HttpClient

open Registry Http

/-- A read whose result will be used as the authority for a later
    mutation cannot use a cached entry or be redirected. -/
def checkedRead (res : Response) : Outcome :=
  if 300 ≤ res.status && res.status < 400 then
    .error ⟨"EUNSAFEREDIRECT","Refusing a redirected account request"⟩
  else .ok res

def Client.direct (cl : Client) (req : Request) : IO Outcome :=
  dispatch (mode cl.cfg) req.url none false fun _ => do
    let cert := (Address.parse req.url).bind (Credentials.identity cl.cfg)
    return (← attempt cl (cl.prepare {req with cache := false}) cert).bind checkedRead

end Vnpm.Runtime.HttpClient

namespace Vnpm.Runtime.RegistryAPI

open Registry.Http

def conceal (secrets : List String) (text : String) : String :=
  secrets.foldl (fun s value => if value.isEmpty then s else s.replace value "***") text

/-- Scrub replies at the data boundary. A reflected password in a notice
    can otherwise be printed before the next OTP prompt. Never apply
    substitutions to JSON that has already been rendered for the user. -/
def sensitive (secrets : List String) (outcome : Outcome) : Outcome :=
  outcome.map fun r =>
    let secrets := ((r.json.getD .null).text "token") :: secrets
    let mask := conceal secrets
    let headers := r.headers.map fun (k,v) =>
      (k, if k == "npm-notice" || k == "www-authenticate" then mask v else v)
    let body := if r.status < 400 && r.json.isSome then r.body else
      let content := (r.json.map (·.render)).getD r.text
      let quoted := secrets.map fun s => ((Json.quote s).drop 1 |>.dropEnd 1).toString
      if (secrets ++ quoted).any fun s => !s.isEmpty && content.contains s then
        (Json.obj [("error",.str "***")]).render.toUTF8
      else r.body
    {r with reason := mask r.reason, headers, body}

def direct (cl : HttpClient.Client) (req : Registry.Http.Request) : Run Json := do
  let res ← response cl req (← cl.direct req)
  take (HttpClient.jsonBody cl.cfg res)

end Vnpm.Runtime.RegistryAPI
