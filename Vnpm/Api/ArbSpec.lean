import Vnpm.Api.Protocol
import Vnpm.Package.Spec

namespace Vnpm.Api.ArbSpec
open Package

def prop (key : String) (value : Option String) : Json.Fields :=
  match value with
  | some s => [(key, .str s)]
  | none => []

def identifier (request : Spec.Request) : Json.Fields :=
  prop "name" request.name ++ prop "escapedName" request.escapedName? ++ prop "scope" request.scope?

def nullable (value : Option String) : Json := (value.map Json.str).getD .null

def base (s : Spec.Result) : Json.Fields :=
  [("type", .str s.type), ("raw", .str s.request.raw), ("rawSpec", .str s.request.rawSpec),
   ("saveSpec", nullable s.save?), ("fetchSpec", nullable s.fetch?)] ++ identifier s.request ++
   (if s.registry then [("registry", .bool true)] else [])

def gitFields (g : Spec.Git) : Json.Fields :=
  prop "gitRange" g.attrs.range ++
  (if g.attrs.noFragment then [("gitCommittish", .null)] else prop "gitCommittish" g.attrs.commit) ++
  prop "gitSubdir" g.attrs.subdir

def extra (origin : String) : Spec.Source → Json.Fields
  | .path _ => [("where", .str origin)]
  | .git g => gitFields g
  | .alias request constraint =>
    [("subSpec", .obj (base ⟨request,.registry constraint⟩))]
  | _ => []

def hosted : Spec.Source → Bool
  | .git g => g.hosted.isSome
  | _ => false

def warnings : Spec.Source → List String
  | .git g => g.attrs.warnings
  | _ => []

/-- Missing properties are materialized as undefined by the adapter. An
    explicit JSON null, e.g. for a registry saveSpec, remains null. -/
def describe (origin : String) (s : Spec.Result) : Json :=
  .arr [.obj (base s ++ extra origin s.source), .bool (hosted s.source),
    .arr ((warnings s.source).map Json.str)]

def failure (raw : String) (e : Spec.Error) : Error :=
  if e.code == "ERR_INVALID_URL" then
    { name := "TypeError", message := e.message, code := e.code, details := [("input",.str raw)] }
  else if e.message == "URI malformed" then { name := "URIError", message := e.message }
  else { message := e.message, code := e.code }

def resolve (ctx : Spec.Context) (name : Option String) (spec raw : String) :
    Except Spec.Error Spec.Result := do
  Spec.resolveRequest ctx (← Spec.request name spec (some raw))

def report (origin raw : String) (result : Except Spec.Error Spec.Result) : Result :=
  (result.map (describe origin)).mapError (failure raw)

def plan : Json → Result
  | .arr [.str "name",.str name,.str raw] =>
    ((Spec.validateName name raw).map fun _ => .obj (identifier ⟨raw,some name,""⟩)).mapError (failure raw)
  | .arr [.str "parse",.str cwd,.str home,.str origin,.str raw] =>
    report origin raw (Spec.parse ⟨Config.Path.absolute cwd origin,home⟩ raw)
  | .arr [.str "resolve",.str cwd,.str home,.str origin,.str name,.str spec,.str raw] =>
    report origin spec (resolve ⟨Config.Path.absolute cwd origin,home⟩ (some name) spec raw)
  | _ => .error invalid

end Vnpm.Api.ArbSpec
