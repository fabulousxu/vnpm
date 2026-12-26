import Vnpm.Config.CI
import Vnpm.Registry.Proxy
import Vnpm.Registry.Submit
import Vnpm.Data.Form

namespace Vnpm.Registry.Oidc

open Config Http Address

def enabled (env : Environment) : Bool := CI.github env || CI.gitlab env || CI.circle env

def secure (u : URL) : Bool :=
  u.scheme == "https" || (u.scheme == "http" && ["127.0.0.1","[::1]"].contains (Proxy.hostname u))

def usable (token : String) : Bool :=
  !token.isEmpty && token.toList.all fun c => 32 < c.toNat && c.toNat < 127

inductive Identity where
  | token (value : String)
  | request (req : Request)

def audience (endpoint registry : URL) : String :=
  let params := Form.parse (endpoint.query.dropPrefix "?").toString
  endpoint.origin ++ endpoint.path ++ "?" ++
    Form.query (params ++ [("audience","npm:" ++ Proxy.hostname registry)])

/-- Both CI identity requests use make-fetch-happen's defaults. Do not
    inherit any of the registry client's session or command headers. -/
def transportHeaders : Headers :=
  [("user-agent","minipass-fetch/6.0.1 (+https://github.com/isaacs/minipass-fetch)"),
   ("accept-encoding","gzip,deflate"),("connection","keep-alive")]

def actionsRequest (endpoint target : URL) (secret : String) : Request :=
  { url := audience endpoint target
    headers := [("accept","application/json"),("authorization","Bearer " ++ secret)] ++ transportHeaders
    cache := false }

def identity (env : Environment) (target : URL) : Option Identity := do
  let token := (env.lookup "NPM_ID_TOKEN").getD ""
  if !token.isEmpty then
    guard (usable token)
    return .token token
  guard (CI.github env)
  let endpoint ← Address.parse (← env.lookup "ACTIONS_ID_TOKEN_REQUEST_URL")
  let secret ← env.lookup "ACTIONS_ID_TOKEN_REQUEST_TOKEN"
  guard (secure endpoint && usable secret)
  return .request (actionsRequest endpoint target secret)

structure Plan where
  endpoint : String
  key : String
  source : Identity

/-- Exchange uses an absolute path at the registry origin. Require the
    selected root to be trusted independently of the package or project. -/
def allowed (target trusted : URL) : Bool :=
  secure target && sameOrigin target trusted && target.path == "/" && trusted.path == "/" &&
    target.query.isEmpty && trusted.query.isEmpty

def prepare (env : Environment) (target trusted : URL) (escaped : String) : Option Plan :=
  if enabled env && allowed target trusted && !escaped.isEmpty then
    (identity env target).map fun source =>
      ⟨target.origin ++ "/-/npm/v1/oidc/token/exchange/package/" ++ escaped,
        "//" ++ target.host ++ "/:_authToken",source⟩
  else none

def response (field : String) (out : Outcome) : Option String := do
  let .ok reply := out | none
  guard (200 ≤ reply.status && reply.status < 300)
  let value := (← reply.json).text field
  guard (usable value)
  return value

def exchangeRequest (headers : Headers) (endpoint token : String) : Request :=
  let normal := headers.filter fun p => p.1 != "authorization" && p.1 != "content-length"
  {url := endpoint,cache := false,
   headers := [("authorization","Bearer " ++ token),("content-length","0")] ++ normal}

structure Grant where
  key : String
  token : String
  idToken : String

def Grant.binding (g : Grant) : String × Value := (g.key, .text g.token)

/-- A failed optional exchange leaves the caller's configuration intact.
    No token or response is stored across packages. -/
def install (cfg : Layers) (result : Option Grant) : Layers :=
  match result with
  | none => cfg
  | some g =>
    let cli := cfg.atSource .cli
    cfg.set .cli {cli with bindings := g.binding :: cli.bindings}

/-- Remove only the occurrence added by the previous exchange. Later
    edits and shadowed values from every source must remain available. -/
def withdraw (cfg : Layers) (temporary : Option (String × Value)) : Layers :=
  match temporary with
  | none => cfg
  | some binding =>
    let cli := cfg.atSource .cli
    cfg.set .cli {cli with bindings := cli.bindings.erase binding}

/-- A diagnostic cannot carry the request, credentials or response text.
    For a failed exchange retain only whether the service provided a message. -/
inductive Diagnostic where
  | permissions | noIdentity | invalidUrl
  | failedIdentity | missingValue
  | failedExchange (hasMessage : Bool)
  | missingToken | granted
  deriving BEq

def skipped (env : Environment) : Option Diagnostic := do
  guard (enabled env && !CI.present env "NPM_ID_TOKEN")
  if !CI.github env then return .noIdentity
  let url := (env.lookup "ACTIONS_ID_TOKEN_REQUEST_URL").getD ""
  if url.isEmpty || !CI.present env "ACTIONS_ID_TOKEN_REQUEST_TOKEN" then return .permissions
  if (Address.parse url).isNone then return .invalidUrl
  none

def rejectedIdentity : Outcome → Diagnostic
  | .ok r => if 200 ≤ r.status && r.status < 300 then .missingValue else .failedIdentity
  | .error _ => .failedIdentity

def rejectedExchange : Outcome → Diagnostic
  | .ok r =>
    if 200 ≤ r.status && r.status < 300 then .missingToken
    else .failedExchange (r.json.any fun doc => !(doc.text "message").isEmpty)
  | .error _ => .failedExchange false

def obtain {m : Type → Type} [Monad m] (p : Plan) (headers : Headers)
    (get post : Request → m Outcome) (notify : Diagnostic → m Unit := fun _ => pure ()) :
    m (Option Grant) := do
  let id ← match p.source with
    | .token v => pure v
    | .request req => do
      let out ← get req
      let some value := response "value" out | do
        notify (rejectedIdentity out)
        return none
      pure value
  let out ← post (exchangeRequest headers p.endpoint id)
  let some token := response "token" out | do
    notify (rejectedExchange out)
    return none
  notify .granted
  return some ⟨p.key,token,id⟩

def exchange {m : Type → Type} [Monad m] (dry offline : Bool) (plan : Option Plan) (headers : Headers)
    (get post : Request → m Outcome) (notify : Diagnostic → m Unit := fun _ => pure ()) :
    m (Option Grant) :=
  if dry || offline then pure none else
    match plan with
    | none => pure none
    | some p => obtain p headers get post notify

end Vnpm.Registry.Oidc
