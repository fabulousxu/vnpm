import Vnpm.Registry.Metadata
import Vnpm.Api.Transport

namespace Vnpm.Api.Packument

open Package Registry

/-- Pacote chooses the in-memory key in its constructor. Later requests
    for full metadata (signatures and 404 retries) keep that key. -/
structure Format where
  before : Bool
  full : Bool
  signing : Bool
  deriving Repr

def Format.cache (f : Format) := f.before || f.full
def Format.complete (f : Format) := f.cache || f.signing

structure Document where
  name : Spec.Request
  registry : String
  format : Format

def Document.initial (d : Document) := Metadata.request d.registry d.name d.format.complete
def Document.key (d : Document) := Metadata.key d.initial.url d.format.cache

def Document.retry (d : Document) : Option Http.Request :=
  if d.format.complete then none else some (Metadata.request d.registry d.name true)

def headerData (headers : Http.Headers) :=
  Json.obj (headers.map fun (k,v) => (k,Json.str v))

def Document.json (d : Document) (input : Json) (p : Transport.Prepared) :=
  Json.obj [("key",.str d.key),("spec",.str d.initial.packageId),("registry",.str d.registry),
    ("headers",headerData d.initial.headers),
    ("fallback",(d.retry.map fun r => headerData r.headers).getD .null),
    ("input",input),("plan",p.json.set "permit"
      (.bool (Transport.permit p.mode p.method (Transport.populated input "cache"))))]

def Document.input (d : Document) (data : Json) : Json :=
  .obj [("registry",.str (d.registry.dropEndWhile (· == '/')).toString),
    ("absolute",.bool true),("path",.str d.initial.url),("method",.str "GET"),
    ("fields",data.get "fields"),("force",data.get "force"),
    ("cache",data.get "cache"),("offline",data.get "offline"),
    ("preferOnline",data.get "preferOnline"),("preferOffline",data.get "preferOffline")]

def prepare (d : Document) (data : Json) : Result := do
  let input := d.input data
  let p ← Transport.prepare input
  if p.method != "GET" || !d.initial.headers.all Http.safeHeader then throw invalid
  return d.json input p

def target (name version : String) : Except Error Spec.Request := do
  let .ok req := Spec.request (some name) version | throw invalid
  if req.name.isNone || version.contains '\x00' then throw invalid
  let .ok spec := Spec.parse ⟨"/","/"⟩ req.raw | throw invalid
  if !spec.registry || spec.type == "alias" || spec.request.name != req.name then throw invalid
  return req

def plan : Json → Result
  | .arr [.str name,.str version,.obj hints,.bool before,.bool full,.bool signing] => do
    let req ← target name version
    let data := Json.obj hints
    let url ← Transport.pick (data.set "spec" (.str req.raw))
    prepare ⟨req,url,⟨before,full,signing⟩⟩ data
  | _ => .error invalid

end Vnpm.Api.Packument
