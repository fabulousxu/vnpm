import Vnpm.Api.Wire
import Vnpm.Archive.PackPlan
import Vnpm.Archive.Writer
import Vnpm.Registry.SourcePolicy

namespace Vnpm.Api.Pack

open Package Vnpm.Archive

def absolute (p : String) : Bool :=
  p.startsWith "/" && !p.contains '\x00' && Config.Path.absolute "/" p == p

def lookup (policy : Json) (kind : String) :=
  ((policy.get kind).string?).getD "all"

def permission (s : Spec.Result) (policy : Json) (root exception : Bool) : Except Error Unit :=
  let kind := Registry.SourcePolicy.kind s
  let value := lookup policy kind
  if exception || Registry.SourcePolicy.allowed value root then .ok ()
  else
    let which := if value == "root" then " non-root" else ""
    .error {
      code := "EALLOW" ++ kind.toUpper, details := [("package",.str s.format)]
      message := s!"Fetching{which} packages of type \"{kind}\" have been disabled"}

/-- A named directory is the subject of pack. A resolved source is a
    second fetch, allowed as a remote only for registry-typed requests. -/
def authorize (s : Spec.Result) (policy : Json) (root registryUrl : Bool) : Except Error Unit :=
  let kind := Registry.SourcePolicy.kind s
  permission s policy root ((root && kind == "directory") || (registryUrl && kind == "remote"))

def origin (s : Spec.Result) : String :=
  match s.registryTarget? with
  | some (req,_) => req.name.getD "undefined" ++ "@" ++ req.rawSpec
  | none => s.save?.getD s.request.rawSpec

def describe (s : Spec.Result) (ignore write : Bool) : Json :=
  let r := (s.registryTarget?.map Prod.fst).getD s.request
  .obj [("type",.str s.type),("registry",.bool s.registry),
    ("from",.str (origin s)),("fetch",.str (s.fetch?.getD "")),
    ("name",.str (r.name.getD "")),("rawSpec",.str r.rawSpec),
    ("hooks",.bool (s.type == "directory" && !ignore)),("write",.bool write)]

def plan : Json → Result
  | .arr [.str cwd,.str home,.str raw,.obj policy,.bool ignore,.bool write] => do
    if !absolute cwd || !absolute home || raw.contains '\x00' then throw invalid
    let s ← (Spec.parse ⟨cwd,home⟩ raw).mapError fun e => {code := e.code, message := e.message}
    authorize s (.obj policy) true false
    return describe s ignore write
  | _ => .error invalid

def checkOverrides (t : Graph.Tree) : Except Error Unit :=
  let names := PackPlan.offenders t
  if names.isEmpty then .ok ()
  else .error {
    code := "EBUNDLEOVERRIDE", message := PackPlan.refusal names
    details := [("packages",.arr (names.map Json.str))]}

def component (pkg : Json) (key : String) : String :=
  ((pkg.get? key).map Inspect.asString).getD "undefined"

def destination (pkg : Json) : Except Error Path :=
  (Contents.destination (component pkg "name") (component pkg "version")).mapError
    (fun message => {code := "EPACKUNSAFE", message})

def warnings (items : List (String × String)) : Json :=
  .arr (items.map fun (k,v) => .arr [.str k,.str v])

def archive (entries : Array Entry) (messages : List (String × String)) (bound : Nat) :
    Wire.Reply :=
  match Writer.write entries bound with
  | .error e => .error {code := "TAR_BAD_ARCHIVE", message := e}
  | .ok bytes => .ok ⟨warnings messages,bytes⟩

end Vnpm.Api.Pack
