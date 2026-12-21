import Vnpm.Api.PackFetch
import Vnpm.Api.Transport
import Vnpm.Registry.Download

namespace Vnpm.Api.PackRemote

open Registry Address Transport

/-- Direct URLs are selected by the user. A URL supplied by registry
    metadata may inherit caller headers and credentials only inside
    the registry that selected the package. -/
structure Access where
  scope : URL
  inheritOptions : Bool
  deriving Repr

def access (authority : Option URL) (target : URL) : Access :=
  let root := {target with path := "/", query := ""}
  match authority with
  | none => ⟨root,true⟩
  | some base =>
    if Submit.under base target then ⟨base,true⟩ else ⟨root,false⟩

def requestData (route : Access) (target : URL) (data : Json) : Json :=
  .obj [
    ("registry",.str route.scope.format),("absolute",.bool true),("path",.str target.format),
    ("method",.str "GET"),("fields",if route.inheritOptions then data.get "fields" else .arr []),
    ("force",.bool (route.inheritOptions && populated data "force")),
    ("cache",data.get "cache"),("offline",data.get "offline"),
    ("preferOnline",data.get "preferOnline"),("preferOffline",data.get "preferOffline")]

def transport (route : Access) (target : URL) (data : Json) : Result := do
  let request := requestData route target data
  let params ← Transport.prepare request
  if params.target != target || params.method != "GET" ||
      (!route.inheritOptions && params.identity.isSome) then throw badUrl
  let plan := params.json.set "permit" (.bool (permit params.mode params.method (populated request "cache")))
  return .arr [.bool route.inheritOptions,request,plan]

def route : Json → Result
  | .arr [scope,.str address,.obj fields] => do
    let some target := Address.parse address | throw badUrl
    let authority ← match scope with
      | .null => pure none
      | .str base =>
        if base.contains '?' || base.contains '#' then throw badUrl
        let some root := Address.parse base | throw badUrl
        pure (some root)
      | _ => throw invalid
    transport (access authority target) target (.obj fields)
  | _ => .error invalid

def claim : Json → Except Error (Option String)
  | .null => .ok none
  | .str raw =>
    let expected := Integrity.parse raw
    if expected.isEmpty then .error (Api.Archive.failure Integrity.invalid)
    else .ok (some (Integrity.render expected))
  | _ => .error invalid

def algorithm (sri : Option String) (fallback : String) : Except Error Integrity.Algorithm :=
  match sri with
  | some _ => Api.Archive.algorithm sri
  | none => PackDigest.algorithm (.str fallback)

def settings (registry host : String) :=
  ({} : Config.Layers).set .cli {bindings := [("registry",.text registry),("replace-registry-host",.text host)]}

def target (resolved origin name label : String) (sri : Option String) : Download.Target :=
  let id := if name.isEmpty then "" else name ++ "@"
  let label := if label.isEmpty then "remote:" ++ id ++ resolved else label
  {url := resolved, origin, packageId := id ++ origin, label, expected := sri, cacheTarball := false}

def describe (t : Download.Target) (alg : Integrity.Algorithm) : Json :=
  let headers := t.request.headers.map (fun (key,value) => (key,Json.str value))
  .obj [("resolved",.str t.url),("spec",.str t.packageId),("algorithm",.str alg.label),("headers",.obj headers)]

def plan : Json → Result
  | .arr [.str raw,.str name,.str registry,.str host,.str label,expected,.str fallback] => do
    let some _ := Address.parse raw | throw badUrl
    let sri ← claim expected
    let alg ← algorithm sri fallback
    let resolved ← (Download.replaceHost (settings registry host) raw).mapError
      fun e => {code := e.code,message := e.message,name := "TypeError"}
    let some dest := Address.parse resolved | throw badUrl
    if dest.path.startsWith "//" then throw badUrl
    let t := target resolved raw name label sri
    if !t.request.headers.all Http.safeHeader then throw invalid
    return describe t alg
  | _ => .error invalid

end Vnpm.Api.PackRemote
