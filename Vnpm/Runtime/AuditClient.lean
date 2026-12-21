import Vnpm.Audit.Bulk
import Vnpm.Runtime.Archive
import Vnpm.Runtime.AccountRequest
import Vnpm.Install.Command

namespace Vnpm.Runtime.AuditClient

open Config Registry Http CLI HttpClient Vnpm.Audit

/-- Node and gzip are trusted only for compression and decompression.
    Neither sees a registry, a file name, an OTP or a package credential. -/
def compress (node : String) (data : ByteArray) : IO (Except String ByteArray) := do
  if node == (← IO.appPath).toString then return .error "Node executable not found"
  let script := "const z=require('node:zlib'),f=require('node:fs');" ++
    "process.stdout.write(z.gzipSync(f.readFileSync(0)))"
  let output ← IO.Process.binOutput {
    cmd := node, args := #["--no-global-search-paths", "-e", script], inheritEnv := false
    env := #[("NODE_DISABLE_COMPILE_CACHE", some "1")]} (some data)
  if output.exitCode != 0 then return .error "gzip compression failed"
  match ← Archive.gunzip output.stdout with
  | .error e => return .error e
  | .ok decoded =>
    if decoded != data then return .error "gzip round trip failed"
    return .ok output.stdout

/-- POST is the bulk read protocol. It must neither invalidate a package
    cache entry nor replay the inventory at a redirect target. -/
private def send (node : String) (cl : Client) (req : Request) (body : ByteArray) : IO Outcome := do
  let base := cl.cfg.string "registry"
  let some registry := Address.parse base | return .error ⟨"ERR_INVALID_URL","Invalid registry URL"⟩
  let some dest := Address.parse req.url | return .error ⟨"ERR_INVALID_URL","Invalid URL"⟩
  if !registry.query.isEmpty || base.contains '#' || !Submit.under registry dest ||
      req.url != joinUrl base Bulk.endpoint then
    return .error ⟨"EUNSAFEURL","Refusing audit outside the selected registry"⟩
  let compressed ← match ← compress node body with
    | .ok bytes => pure bytes
    | .error e => return .error ⟨"EGZIP",e⟩
  let change : Submit.Change := {method := .post,data := some compressed}
  let request := cl.prepare (Submit.annotate req change)
  let started ← cl.started
  let output ← attempt cl request (Credentials.identity cl.cfg dest) (some change)
  if let .ok res := output then cl.completed "POST" res started
  if output.toOption.any (fun r => 300 ≤ r.status && r.status < 400) then
    return .error ⟨"EUNSAFEREDIRECT","Refusing a redirected audit request"⟩
  let secrets := request.headers.filterMap fun (key,v) =>
    if key == "npm-otp" then some v
    else if key == "authorization" then some ((v.splitOn " ").getLast?.getD v)
    else none
  return (RegistryAPI.sensitive secrets output).map fun r =>
    {r with headers := r.headers.map fun (k,v) => (k,RegistryAPI.conceal secrets v)}

/-- A selector may ask about an empty object (for instance :root:vuln).
    An offline selector must fail explicitly, as a synthetic empty reply
    would assert that no nodes matched. -/
def selector (node : String) (cl : Client) (body : Json) : RegistryAPI.Run Json := do
  let req := Bulk.request (cl.cfg.string "registry")
  let raw ← dispatch (mode cl.cfg) req.url none false fun _ => send node cl req body.render.toUTF8
  let res ← RegistryAPI.response cl req raw "POST"
  RegistryAPI.take (jsonBody cl.cfg res)

structure Failure where
  message : String
  response : Option Response := none

def headers (r : Response) : Json :=
  let rows := r.headers.filter fun (k,_) => !["authorization","proxy-authorization","set-cookie",
    "cookie","npm-otp","x-fetch-attempts"].contains k
  let keys := (rows.map Prod.fst).eraseDups
  let entries := keys.map fun k => (k,Json.arr (rows.filterMap fun (name,v) =>
    if name == k then some (.str v) else none))
  Json.object (entries ++ [("x-fetch-attempts",.arr [.str "1"])])

def error (cfg : Layers) (failure : Failure) : Result := Id.run do
  let message := redact failure.message
  let warning := Install.Command.warning cfg "audit" message
  let base := commandError cfg "" "audit endpoint returned an error"
  let body := failure.response.map fun r => r.json.getD (.str r.text)
  let output := if cfg.flag "json" then
      let info := failure.response.toList.flatMap fun r =>
        [("method",Json.str "POST"),("uri",.str (redact r.url)),("headers",headers r),
          ("statusCode",.num r.status),("body",body.getD .null)]
      let empty := Json.obj [("summary",.str ""),("detail",.str "")]
      (Json.obj ([("message",.str message)] ++ info ++ [("error",empty)])).render "  "
    else match body with
      | some (.str text) => text
      | value => Inspect.value value (cfg.string "color" == "always") 2
  return {base with stderr := warning ++ base.stderr,stdout := redact output ++ "\n"}

abbrev Answer := Except Failure Json

/-- A direct Arborist call can select a registry for the inventory POST.
    Do not change the registry for package and advisory metadata. -/
def destination (cfg : Layers) (base : String) : Layers :=
  let cli := cfg.atSource .cli
  cfg.set .cli {cli with bindings := ("registry",.text base) :: cli.bindings}

def endpoint (cfg : Layers) (v : Option Json) : Except Graph.Error Layers := do
  let some choice := v | return cfg
  if !Package.Update.truthy choice then return cfg
  let bad : Graph.Error := ⟨"EUNSAFEURL","Invalid audit registry"⟩
  let .str url := choice | throw bad
  let some addr := Address.parse url | throw bad
  if !addr.query.isEmpty || url.contains '#' then throw bad
  return destination cfg url

structure Observer where
  start : String → IO Unit
  stop : String → IO Unit
  showData : String → Json → IO Unit
  failure : Failure → IO Unit := fun _ => pure ()

/-- Only start a report lookup on the same branch as the bulk client.
    An empty payload has a timed lookup but never results in a POST. -/
def preview (offline : Bool) (s : Bulk.Scope) : Option Json :=
  if offline || s.tree.nodes.size ≤ 1 then none else some (Bulk.payload s)

def submitted (p : Option Json) := p.any (!·.fields.isEmpty)

def query (node : String) (cl : Client) (s : Bulk.Scope) (enabled := true) :
    IO (Answer × String) := do
  let cfg := cl.cfg
  let some outcome ← Bulk.query enabled (cfg.flag "offline") (cfg.string "registry") s (send node cl) |
    return (.ok (.obj []),"")
  match outcome with
  | .error e => return (.error ⟨e.message,none⟩,"")
  | .ok res =>
    let notice := RegistryError.notice cfg (← cl.forDisplay res)
    if res.status ≥ 400 then
      return (.error ⟨(RegistryError.cause res "POST").message,some res⟩,notice)
    let some data := res.json | return (.error ⟨invalidJson res,none⟩,notice)
    return (.ok data,notice)

def Observer.begin (obs : Observer) (p : Option Json) : IO Unit := do
  if let some data := p then
    obs.start "auditReport:getReport"
    obs.showData "audit bulk request" data

def Observer.received (obs : Observer) (p : Option Json) (answer : Answer) : IO Bool := do
  if let .error e := answer then obs.failure e
  if p.isSome then obs.stop "auditReport:getReport"
  let body := if submitted p then answer.toOption.getD .null else .null
  obs.showData "audit report" body
  if Package.Update.truthy body then obs.start "auditReport:init"
  return Package.Update.truthy body

def observed (node : String) (cl : Client) (s : Bulk.Scope) (observer : Option Observer) :
    IO ((Answer × String) × Bool) := do
  let some obs := observer | return (← query node cl s, false)
  let p := preview (cl.cfg.flag "offline") s
  obs.begin p
  let result ← query node cl s
  return (result, ← obs.received p result.1)

end Vnpm.Runtime.AuditClient
