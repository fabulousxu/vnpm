import Vnpm.Registry.Unpublish
import Vnpm.Registry.ReleaseCheck
import Vnpm.Runtime.RegistryAPI
import Vnpm.Runtime.PublishManifest

namespace Vnpm.UnpublishCommand

open CLI Config Vnpm.Runtime RegistryAPI Registry Registry.Unpublish

def require {α} (cfg : Layers) (doc : CommandDoc) (out : Except String α) :=
  take (out.mapError (usageError cfg doc "" ·))

def localPackage (cfg : Layers) (path : String) : Run (Option Json) := do
  let file := System.FilePath.mk path / "package.json"
  match ← file.metadata.toBaseIO with
  | .error (.noFileOrDirectory ..) | .error (.inappropriateType ..) => return none
  | _ => pure ()
  let doc ← take (← readDocument cfg path)
  let (out,notes) ← Publishing.inspect path doc.content []
  for msg in notes.toList.take 1 do log (HttpClient.warnTar cfg "package-json" msg)
  return some (← value cfg out).manifest

def select (loaded : Loaded) (doc : CommandDoc) (path : String) (args : List String) :
    Run (Package.Spec.Result × Layers) := do
  let cfg := loaded.config
  let force := cfg.flag "force"
  let explicit ← match args with
    | [] => pure none
    | [raw] => do
      let p ← spec loaded raw
      require cfg doc (argument p force)
      pure (some p)
    | _ => throw (usageError cfg doc)
  let pkg := (← localPackage cfg path).getD .null
  let p ← match explicit with
    | some p => pure p
    | none => do
      if pkg == .null then throw (usageError cfg doc)
      let version := pkg.text "version"
      if version.isEmpty && !force then throw (usageError cfg doc "" wholeError)
      let ctx := Package.Spec.Context.mk loaded.ctx.cwd loaded.ctx.home
      let raw := if version.isEmpty then "*" else version
      take ((Package.Spec.resolve ctx (pkg.text "name") raw).mapError fun e => commandError cfg e.code e.message)
  let some name := p.request.name |
    throw (commandError cfg "" "Cannot read properties of undefined (reading 'indexOf')")
  if name != pkg.text "name" then return (p,cfg)
  for (key,_) in ReleaseCheck.fields cfg pkg do log (publishUnknown cfg key)
  return (p,ReleaseCheck.overlay cfg cfg pkg)

/-- Pacote first asks for the installation document, with a fallback
    to full metadata for registries without the abbreviated format. -/
def versions (cl : HttpClient.Client) (p : Package.Spec.Request) : Run (List String) := do
  let target := {p with rawSpec := "*"}
  let mk := fun full =>
    let req := HttpClient.packumentRequest cl.cfg target full
    {req with url := req.url ++ "?write=true"}
  let full := (ReleasePolicy.cutoff cl.cfg 0).isSome
  let mut req := mk full
  let mut out ← cl.fetch req
  if let .ok r := out then
    if !full && r.status == 404 then
      req := mk true
      out ← cl.fetch req
  let res ← response cl req out
  let pkg ← take (HttpClient.jsonBody cl.cfg res)
  if pkg == .null then throw (commandError cl.cfg "" "Cannot set properties of null (setting '_contentLength')")
  return keys pkg

/-- After the initial guard, a missing resource means it has already
    disappeared. All other transport and registry errors are propagated. -/
def optional (cl : HttpClient.Client) (ep : Endpoint) (out : Http.Outcome)
    (method : String) : Run (Option Http.Response) := do
  if let .ok r := out then
    if r.status == 404 then
      log (RegistryError.notice cl.cfg (← cl.forDisplay r))
      return none
  return some (← response cl ep.request out method)

def current (cl : HttpClient.Client) (base : Endpoint) : Run (Option Json) := do
  let ep := {base with path := base.path ++ "?write=true"}
  let some r ← optional cl ep (← cl.fetch ep.request) "GET" | return none
  return some (← take (HttpClient.jsonBody cl.cfg r))

def send (cl : HttpClient.Client) (ep : Endpoint) (op : Submit.Change) : Run Bool := do
  let out ← cl.submitDirect ep.base ep.request op
  let status ← match out with
    | .ok none => return false
    | .ok (some r) => pure (.ok r)
    | .error e => pure (.error e)
  return (← optional cl ep status op.method.text).isSome

def remove (cl : HttpClient.Client) (doc : CommandDoc) (ep : Endpoint) (name : String)
    (version : Option String) : Run Unit := do
  let cfg := cl.cfg
  let some pkg ← current cl ep | return
  let action ← require cfg doc (plan name version (cfg.flag "force") (cfg.flag "dry-run") pkg)
  if action == .skip then return
  let checked := fun (x : Except String String) => take (x.mapError (commandError cfg "EUNPUBLISH"))
  let rev ← checked (revision name pkg)
  let target := {ep with path := suffix ep.path rev}
  match action with
  | .skip => return
  | .removeAll => discard (send cl target {method := .delete})
  | .revise v =>
    let updated ← value cfg (rewrite pkg v)
    let file ← checked (tarball ep.base name v pkg)
    unless ← send cl target (Submit.json .put updated) do return
    let some refreshed ← current cl ep | return
    let fresh ← checked (confirmation name v refreshed)
    discard (send cl {ep with path := suffix file fresh} {method := .delete})

def execute (loaded : Loaded) (doc : CommandDoc) (args : List String) : Run Result := do
  let jobs ← take (← Vnpm.Runtime.targets loaded)
  let client ← start loaded doc.path
  for job in jobs do
    let (p,cfg) ← select loaded doc job.path args
    let cl := {client with cfg}.preferOnline
    let name := p.request.name.getD ""
    let version := if p.type == "version" then some p.request.rawSpec else none
    let available ← versions cl p.request
    require cfg doc (check name version (cfg.flag "force") available)
    unless cfg.flag "dry-run" do
      let ep := RegistryAPI.package cl p (p.request.escapedName?.getD "")
      remove cl doc ep name version
    if cfg.string "loglevel" != "silent" then emit (label name version available)
  return {}

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded doc args)

end Vnpm.UnpublishCommand
