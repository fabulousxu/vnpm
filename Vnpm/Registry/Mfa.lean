import Vnpm.Registry.Oidc
import Vnpm.Data.Uuid

namespace Vnpm.Registry.Mfa

open Http Config

def clean (raw : String) : Option String :=
  let value := raw.replace " " ""
  if !value.isEmpty && value.toList.all Char.isDigit then some value
  else if raw.length == 64 && raw.toList.all Uuid.hex then some raw
  else none

def grant (cfg : Layers) (value : String) : Layers :=
  let cli := cfg.atSource .cli
  cfg.set .cli {cli with bindings := ("otp",.text value) :: cli.bindings}

def challenge (r : Response) : Bool := Id.run do
  if r.status != 401 then return false
  let raw := (r.headers.lookup "www-authenticate").getD ""
  let methods := (raw.splitOn ",").map (·.trimAscii.toString.toLower)
  if methods.contains "ipaddress" then return false
  return methods.contains "otp" || ((r.json.isNone || raw.isEmpty) && r.text.contains "one-time pass")

def trusted (cfg : Layers) (target : Address.URL) : Bool :=
  priority.any fun source =>
    source != .project && (cfg.atSource source).bindings.any fun (key,v) =>
      (key == "registry" || (key.startsWith "@" && key.endsWith ":registry")) &&
      (cfg.set .project {}).get key == some v &&
      (Address.parse v.render).any fun base => Submit.under base target

def configured (cfg : Layers) (url : String) : Bool :=
  (Address.parse url).any (trusted cfg)

/-- Retry only an explicit challenge from the original request on a
    trusted registry path. A redirected reply is not an authority for OTP. -/
def eligible (cfg : Layers) (interactive : Bool) (req : Request) (r : Response) : Bool :=
  interactive && !cfg.flag "offline" && !cfg.flag "dry-run" && challenge r && r.url == req.url &&
    (Address.parse req.url).any fun target => Oidc.secure target && trusted cfg target

/-- A retry cannot recursively challenge a second time or change the
    request payload. Only the scoped client configuration is replaced. -/
def retry {m : Type → Type} [Monad m] {α : Type} (cfg : Layers) (interactive : Bool)
    (req : Request) (first : α) (reply : Option Response)
    (ask : Response → m (Option String)) (send : Layers → m α) : m α := do
  let some r := reply | return first
  unless eligible cfg interactive req r do return first
  let some code ← ask r | return first
  unless Oidc.usable code do return first
  send (grant cfg code)

end Vnpm.Registry.Mfa
