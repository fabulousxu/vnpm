import Vnpm.Audit.Trust
import Vnpm.Runtime.Sigstore
import Vnpm.Runtime.AccountRequest
import Vnpm.Runtime.RegistryManifest

namespace Vnpm.Runtime.SignatureTrust

open Vnpm.Audit Signatures RegistryAPI Config Registry CLI

def providerFailure (cfg : Layers) (failure : Json) :=
  let code := failure.text "code"
  let message := redact (failure.text "message" "TUF verification failed")
  let cause := redact (failure.text "cause")
  if cause.isEmpty then commandError cfg code message else
  let header := if code.isEmpty then "" else ScriptLog.line cfg "error" "code" code
  {exitCode := 1,errorCode := code,
   stderr := header ++ logLines cfg "error" message ++ ScriptLog.line cfg "error" "cause" cause ++ exitLog cfg
   stdout := if cfg.flag "json" then jsonError code message cause else ""}

def checked {α} (cfg : Layers) (answer : Except Signatures.Error α) : Run α :=
  take (answer.mapError (HttpClient.selectionFailure cfg))

def options (cfg : Layers) :=
  let number := HttpClient.number cfg
  Json.obj [("retries",.num (number "fetch-retries" 2)),("factor",.num (number "fetch-retry-factor" 10)),
    ("minTimeout",.num (number "fetch-retry-mintimeout" 10000)),
    ("maxTimeout",.num (number "fetch-retry-maxtimeout" 60000))]

def fallback (cl : HttpClient.Client) (base url : String) : Run (List Key) := do
  log (warnText cl.cfg ("Fetching verification keys using TUF failed.  Fetching directly from " ++ base ++ "."))
  let req : Http.Request := {url,cache := false}
  let outcome ← cl.direct req
  if let .ok r := outcome then
    if [400,404].contains r.status then
      log (RegistryError.notice cl.cfg (← cl.forDisplay r))
      return []
  let res ← response cl req outcome
  let body ← take (HttpClient.jsonBody cl.cfg res)
  checked cl.cfg (keys false body)

structure Store where
  cache : String
  rings : Graph.Map (List Key)

def load (loaded : Loaded) (cl : HttpClient.Client) (registries : List String) : Run Store := do
  let cfg := cl.cfg
  if cfg.flag "offline" then
    throw (commandError cfg "ENOTCACHED" "Cannot refresh the trusted signature keys in offline mode")
  let some cache := Trust.cachePath cfg loaded.paths.localPrefix |
    throw (commandError cfg "ETUFCACHE" "Unsafe TUF cache")
  let sources ← checked cfg (registries.mapM (Trust.source cfg))
  let names := sources.map Trust.Source.target
  let result ← take ((← Sigstore.targets loaded.ctx cache names (options cfg)
    (HttpClient.number cfg "fetch-timeout" 300000)).mapError (commandError cfg "ESIGSTORE"))
  if let some failure := result.get? "failure" then throw (providerFailure cfg failure)
  let .arr parts := result.get "values" | throw (commandError cfg "ETUFTARGET" Trust.badTarget.message)
  let decisions ← checked cfg (Trust.decodeAll sources parts)
  let mut rings : Graph.Map (List Key) := {}
  for (s,decision) in decisions do
    let ring ← Trust.authority s decision (fallback cl s.base)
    rings := rings.insert s.base ring
  return ⟨cache,rings⟩

end Vnpm.Runtime.SignatureTrust
