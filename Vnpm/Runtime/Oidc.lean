import Vnpm.Registry.Oidc
import Vnpm.Runtime.RegistryAPI

namespace Vnpm.Runtime.HttpClient

open Config Registry Registry.Http

def planFor (env : Environment) (trusted : Layers) (cl : Client) (p : Package.Spec.Request) :
    Option Oidc.Plan := do
  let target ← Address.parse (registry cl.cfg p.scope?)
  let origin ← Address.parse (registry trusted p.scope?)
  Oidc.prepare env target origin (← p.escapedName?)

/-- Both calls are isolated from the registry cache. Do not follow a
    redirect or apply registry authentication on the CI identity GET. -/
def exchangeFor (loaded : Loaded) (cl : Client) (p : Package.Spec.Request) :
    IO (Option Oidc.Grant) :=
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
    (fun req => attempt transport req none) post

def Client.withToken (cl : Client) (grant : Option Oidc.Grant) :=
  {cl with cfg := Oidc.install cl.cfg grant}

def Client.forPackage (cl : Client) (loaded : Loaded) (p : Package.Spec.Request) : IO Client := do
  return cl.withToken (← exchangeFor loaded cl p)

end Vnpm.Runtime.HttpClient
