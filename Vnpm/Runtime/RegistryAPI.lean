import Vnpm.Runtime.Submit
import Vnpm.Runtime.Tarball

namespace Vnpm.Runtime.RegistryAPI

open Config CLI HttpClient Registry.Http

structure Output where
  text : String := ""
  errors : String := ""

abbrev Run := ExceptT CLI.Result (StateT Output IO)

def emit (s : String) : Run Unit := modify fun o => {o with text := o.text ++ s ++ "\n"}

def log (s : String) : Run Unit := modify fun o => {o with errors := o.errors ++ s}

def run (work : Run CLI.Result) : IO CLI.Result := do
  let (answer,out) ← work.run.run {}
  let r := match answer with | .ok r | .error r => r
  return {r with stdout := out.text ++ r.stdout, stderr := out.errors ++ r.stderr}

def take {α} (answer : Except CLI.Result α) : Run α :=
  match answer with
  | .ok x => pure x
  | .error e => throw e

def value {α} (cfg : Layers) (answer : Except String α) : Run α :=
  take (answer.mapError (commandError cfg ""))

def start (loaded : Loaded) (cmd : String) : Run Client := do
  take ((← client loaded cmd).mapError fun e => commandError loaded.config e.code e.message)

def spec (loaded : Loaded) (raw : String) : Run Package.Spec.Result :=
  let ctx : Package.Spec.Context := ⟨loaded.ctx.cwd,loaded.ctx.home⟩
  take ((Package.Spec.parse ctx raw).mapError fun e => commandError loaded.config e.code e.message)

structure Endpoint where
  base : String
  path : String
  id : String := ""
  headers : Headers := []
  cache : Bool := true

def Endpoint.request (endpoint : Endpoint) : Request :=
  {url := joinUrl endpoint.base endpoint.path, packageId := endpoint.id,
   headers := endpoint.headers, cache := endpoint.cache}

def package (cl : Client) (p : Package.Spec.Result) (path : String) : Endpoint :=
  {base := registry cl.cfg p.request.scope?, path, id := p.format}

def response (cl : Client) (req : Request) (outcome : Outcome) (method := "GET") : Run Response := do
  let result ← match outcome with
    | .ok r => pure (.ok (← cl.forDisplay r))
    | .error e => pure (.error e)
  let r ← take (RegistryError.check cl.cfg req result method)
  log (RegistryError.notice cl.cfg r)
  return r

def fetch (cl : Client) (endpoint : Endpoint) : Run Response := do
  response cl endpoint.request (← cl.fetch endpoint.request)

def read (cl : Client) (endpoint : Endpoint) : Run Json := do
  take (jsonBody cl.cfg (← fetch cl endpoint))

def write (cl : Client) (endpoint : Endpoint) (action : Registry.Submit.Change)
    (direct := false) : Run (Option Response) := do
  let req := endpoint.request
  let out ← if direct then cl.submitDirect endpoint.base req action else cl.submit endpoint.base req action
  let result ← match out with
    | .ok none => return none
    | .ok (some r) => pure (.ok r)
    | .error e => pure (.error e)
  return some (← response cl req result action.method.text)

end Vnpm.Runtime.RegistryAPI
