import Vnpm.Registry.Oidc
import Vnpm.Runtime.RegistryAPI
import Vnpm.CLI.Trace

namespace Vnpm.Runtime.HttpClient

open Config Registry Registry.Http CLI

def planFor (env : Environment) (trusted : Layers) (cl : Client) (p : Package.Spec.Request) :
    Option Oidc.Plan := do
  let target ← Address.parse (registry cl.cfg p.scope?)
  let origin ← Address.parse (registry trusted p.scope?)
  Oidc.prepare env target origin (← p.escapedName?)

/-- Both calls are isolated from the registry cache. Do not follow a
    redirect or apply registry authentication on the CI identity GET. -/
def exchangeReporting {m : Type → Type} [Monad m] [MonadLiftT IO m]
    (loaded : Loaded) (cl : Client) (p : Package.Spec.Request)
    (notify : Oidc.Diagnostic → m Unit) : m (Option Oidc.Grant) :=
  let env := loaded.ctx.env
  let trusted := loaded.config.set .project {}
  let plan := planFor env trusted cl p
  let transport := {cl with cfg := trusted,proxy := Proxy.settings trusted env}
  let otp := trusted.string "otp"
  let fields := cl.headers ++ if otp.isEmpty then [] else [("npm-otp",otp)]
  let post := fun (req : Request) =>
    let cert := (Address.parse req.url).bind (Credentials.identity trusted)
    attempt transport req cert (some {method := .post})
  Oidc.exchange (cl.cfg.flag "dry-run") (cl.cfg.flag "offline") plan fields
    (fun req => liftM (attempt transport req none)) (fun req => liftM (post req)) notify

def exchangeFor (loaded : Loaded) (cl : Client) (p : Package.Spec.Request) :
    IO (Option Oidc.Grant) :=
  exchangeReporting loaded cl p (fun _ => pure ())

/-- Only controlled descriptions reach the terminal. An error body may
    itself contain credentials, including when it looks like plain text. -/
def oidcEvent (note : Oidc.Diagnostic) : Trace.Event :=
  let verbose := Trace.event .verbose "oidc"
  match note with
  | .permissions => Trace.event .silly "oidc"
      "Skipped because incorrect permissions for id-token within GitHub workflow"
  | .noIdentity => Trace.event .silly "oidc" "Skipped because no id_token available"
  | .invalidUrl => verbose "Failure with message: Invalid URL"
  | .failedIdentity => verbose "Failed to fetch id_token from GitHub: received an invalid response"
  | .missingValue => verbose "Failed to fetch id_token from GitHub: missing value"
  | .failedExchange supplied => verbose ("Failed token exchange request with body message: " ++
      if supplied then "oidc token exchange failed" else "Unknown error")
  | .missingToken => verbose "Failed because token exchange was missing the token in the response body"
  | .granted => verbose "Successfully retrieved and set token"

def publicationGrant (loaded : Loaded) (cl : Client) (p : Package.Spec.Request) :
    RegistryAPI.Run (Option Oidc.Grant) := do
  let report := fun d => RegistryAPI.log (Trace.terminal cl.cfg (oidcEvent d))
  unless cl.cfg.flag "dry-run" || cl.cfg.flag "offline" do
    if let some d := Oidc.skipped loaded.ctx.env then report d
  exchangeReporting loaded cl p report

def Client.withToken (cl : Client) (grant : Option Oidc.Grant) : Client :=
  {cl with cfg := Oidc.install (Oidc.withdraw cl.cfg cl.temporary) grant
           temporary := grant.map Oidc.Grant.binding}

/-- Start every operation with the unscoped configuration. The callback
    never observes a preceding grant, even when the same client is reused. -/
def Client.acquire {m : Type → Type} [Monad m] (cl : Client)
    (action : Client → m (Option Oidc.Grant)) : m (Client × Option Oidc.Grant) := do
  let base := cl.withToken none
  let grant ← action base
  return (base.withToken grant, grant)

def Client.forPackage (cl : Client) (loaded : Loaded) (p : Package.Spec.Request) : IO Client := do
  let (current, _) ← cl.acquire fun base => exchangeFor loaded base p
  return current

end Vnpm.Runtime.HttpClient
