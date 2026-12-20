import Vnpm.Runtime.Submit
import Vnpm.Runtime.Tarball

namespace Vnpm.Runtime.RegistryAPI

open Config CLI HttpClient Registry.Http

structure Output where
  text : String := ""
  errors : String := ""
  queued : Json.Fields := []

abbrev Run := ExceptT CLI.Result (StateT Output IO)

def emit (s : String) : Run Unit := modify fun o => {o with text := o.text ++ s ++ "\n"}

def log (s : String) : Run Unit := modify fun o => {o with errors := o.errors ++ s}

def queue (fields : Json.Fields) : Run Unit :=
  modify fun o => {o with queued := o.queued ++ fields}

def takeQueued : Run Json.Fields := do
  let fields := (← get).queued
  modify fun out => {out with queued := []}
  return fields

/-- npm output.buffer merges objects in order. An array takes precedence
    over pending object fields such as the URL of a web challenge. -/
def buffered (doc : Json) (display : String → String := id) : Run Unit := do
  let fields ← takeQueued
  let data := match doc with
    | .obj rows => if fields.isEmpty then doc else Json.object (fields ++ rows)
    | _ => doc
  emit (display (data.render "  "))

def run (work : Run CLI.Result) : IO CLI.Result := do
  let (answer,out) ← work.run.run {}
  let r : CLI.Result := match answer with | .ok r | .error r => r
  let stdout := if out.queued.isEmpty || (r.exitCode != 0 && r.stdout.isEmpty) then r.stdout else
    match Json.parse r.stdout with
    | .ok (.obj fields) => (Json.object (out.queued ++ fields)).render "  " ++ "\n"
    | _ => r.stdout ++ (Json.object out.queued).render "  " ++ "\n"
  return {r with stdout := out.text ++ stdout, stderr := out.errors ++ r.stderr}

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

end Vnpm.Runtime.RegistryAPI
