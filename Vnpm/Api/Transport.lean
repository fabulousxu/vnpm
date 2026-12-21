import Vnpm.Api.Request
import Vnpm.Package.Spec

namespace Vnpm.Api.Transport

open Vnpm.Registry Address

/-- Only the names of populated JS options are supplied here. Neither the
    secret itself nor a client key file passes through the Lean protocol. -/
inductive Scheme where
  | bearer | basic | pair | anonymous
  deriving DecidableEq, Repr, BEq

def Scheme.text : Scheme → String
  | .bearer => "bearer"
  | .basic => "basic"
  | .pair => "pair"
  | .anonymous => "anonymous"

structure Choice where
  key : String
  scheme : Scheme
  certificate : Bool
  deriving Repr, BEq, DecidableEq

def choose (token encoded user password : Bool) : Scheme :=
  if token then .bearer else if encoded then .basic else if user && password then .pair else .anonymous

def inspect (fields : List String) (key : String) : Choice :=
  let has := fun s => fields.contains (key ++ s)
  ⟨key, choose (has "_authToken") (has "_auth") (has "username") (has "_password"),
    has "certfile" && has "keyfile"⟩

def Choice.present (c : Choice) := c.scheme != .anonymous || c.certificate

def Choice.json (c : Choice) := Json.arr [.str c.key,.str c.scheme.text,.bool c.certificate]

def first (fields keys : List String) : Option Choice :=
  (keys.map (inspect fields)).find? Choice.present

def select (fields : List String) (force : Bool) (dest : URL) : Option Choice :=
  first fields ((Credentials.keys dest).map (· ++ ":") ++ if force then [""] else [])

def populated (raw : Json) (name : String) := raw.get name == .bool true

def pick (data : Json) : Except Error String := do
  let mut scope := none
  let spec := data.text "spec"
  if !spec.isEmpty then
    match Package.Spec.parse ⟨"/","/"⟩ spec with
    | .error e => throw {code := e.code,message := e.message}
    | .ok value => scope := value.request.scope?
    for name in [scope.getD "",data.text "scope"] do
      if name.isEmpty then continue
      let key := "@" ++ (name.dropPrefix "@").toString ++ ":registry"
      if let some (.str url) := (data.get "registries").get? key then
        if !url.isEmpty then return url
  let registry := data.text "registry"
  return if registry.isEmpty then "https://registry.npmjs.org/" else registry

def badUrl : Error := Request.typeError "Invalid URL" "ERR_INVALID_URL"

def destination (registry path : String) : Except Error (URL × URL) :=
  let base := registry.trimAscii.toString
  if base.contains '?' || base.contains '#' || !path.startsWith "/" ||
      path.contains '#' || path.contains '?' then .error badUrl
  else
    match Address.parse base, Address.parse (Http.joinUrl base path) with
    | some scope,some dest => if Submit.under scope dest then .ok (scope,dest) else .error badUrl
    | _,_ => .error badUrl

/-- A known archive URL can carry a query. Preserve the full URL for
    transport and apply exactly the same path and origin test as for
    relative API calls. The selected registry itself must have no query. -/
def endpoint (registry path : String) (absolute : Bool) : Except Error (URL × URL) :=
  if absolute then
    if registry.contains '?' || registry.contains '#' then .error badUrl
    else
      match Address.parse registry, Address.parse path with
      | some scope,some dest => if Submit.under scope dest then .ok (scope,dest) else .error badUrl
      | _,_ => .error badUrl
  else destination registry path

inductive Policy where
  | local | preferOffline | preferOnline | normal
  deriving DecidableEq, Repr

def Policy.text : Policy → String
  | .local => "only-if-cached"
  | .preferOffline => "force-cache"
  | .preferOnline => "no-cache"
  | .normal => "default"

def policy (offline earlier later : Bool) : Policy :=
  if offline then .local else if earlier then .preferOffline else if later then .preferOnline else .normal

def permit (mode : Policy) (method : String) (cache : Bool) :=
  mode != .local || (cache && (method == "GET" || method == "HEAD"))

structure Prepared where
  base : URL
  target : URL
  identity : Option Choice
  mode : Policy
  method : String

def Prepared.json (p : Prepared) :=
  Json.obj [("base",.str p.base.format),("url",.str p.target.format),
    ("auth",(p.identity.map Choice.json).getD .null),("mode",.str p.mode.text),("method",.str p.method)]

def prepare (data : Json) : Except Error Prepared := do
  let registry ← pick data
  let (scope,dest) ← endpoint registry (data.text "path") (populated data "absolute")
  let fields := (data.get "fields").items.filterMap Json.string?
  let auth := select fields (populated data "force") dest
  let mode := policy (populated data "offline") (populated data "preferOffline") (populated data "preferOnline")
  let method := (data.text "method" "GET").toUpper
  if !["GET","HEAD","POST","PUT","PATCH","DELETE"].contains method then
    throw {code := "EINVALIDMETHOD",message := "Invalid registry request method"}
  return ⟨scope,dest,auth,mode,method⟩

def plan (data : Json) : Result := do
  let p ← prepare data
  return p.json.set "permit" (.bool (permit p.mode p.method (populated data "cache")))

end Vnpm.Api.Transport
