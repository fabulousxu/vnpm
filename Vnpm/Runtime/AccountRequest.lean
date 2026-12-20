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

def direct (cl : HttpClient.Client) (req : Registry.Http.Request) : Run Json := do
  let res ← response cl req (← cl.direct req)
  take (HttpClient.jsonBody cl.cfg res)

end Vnpm.Runtime.RegistryAPI
