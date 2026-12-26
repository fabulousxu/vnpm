import Vnpm.Registry.Account
import Vnpm.Runtime.RegistryAPI

namespace Vnpm.Runtime.RegistryAPI

open Config CLI Registry.Account

def needAuth (cfg : Layers) (text := "This command requires you to be logged in.") :=
  let failure := RegistryError.describe cfg "ENEEDAUTH" text
    "You need to authorize this machine using `npm login`" "need auth"
  {failure with errorCode := "ENEEDAUTH"}

/-- URL-only cache keys cannot distinguish two users of one registry. -/
def accountEndpoint (base path : String) : Endpoint := {base,path,cache := false}

def username (cl : HttpClient.Client) : Run String := do
  let base := cl.cfg.string "registry"
  let p := profile cl.cfg base
  let some name ← lookup p (fun _ => read cl (accountEndpoint base "/-/whoami")) | throw (needAuth cl.cfg)
  return name

end Vnpm.Runtime.RegistryAPI

namespace Vnpm.WhoamiCommand

open CLI Config Vnpm.Runtime RegistryAPI

def execute (loaded : Loaded) : Run Result := do
  let name ← username (← start loaded "whoami")
  let json := loaded.config.flag "json"
  if json && name.isEmpty then return {}
  return .output (if json then Json.quote (redact name) else redact name)

def run (loaded : Loaded) : IO Result := RegistryAPI.run (execute loaded)

end Vnpm.WhoamiCommand
