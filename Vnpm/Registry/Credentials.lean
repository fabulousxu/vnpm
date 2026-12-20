import Vnpm.Registry.Address
import Vnpm.Registry.ResponseCache
import Vnpm.Config.Layers
import Vnpm.Data.Base64

namespace Vnpm.Registry.Credentials

open Address Config Http

/-- npm checks both the slash-terminated key and the key without that
    separator. Each candidate ends at an actual path component boundary. -/
def keys (u : URL) : List String := Id.run do
  let mut current := "//" ++ u.host
  let mut result := [current]
  for part in (u.path.splitOn "/").tail do
    current := current ++ "/"
    result := current :: result
    if !part.isEmpty then
      current := current ++ part
      result := current :: result
  return result

def authorization (cfg : Layers) (key : String) : Option String := do
  let value := fun field => cfg.string (key ++ ":" ++ field)
  let token := value "_authToken"
  if !token.isEmpty then return "Bearer " ++ token
  let auth := value "_auth"
  if !auth.isEmpty then return "Basic " ++ auth
  let user := value "username"
  let secret := value "_password"
  guard (!user.isEmpty && !secret.isEmpty)
  let password ← String.fromUTF8? (Binary.displayBase64 secret)
  return "Basic " ++ Binary.base64 (user ++ ":" ++ password).toUTF8

def certificate (cfg : Layers) (key : String) : Option (String × String) := do
  let cert := cfg.string (key ++ ":certfile")
  let secret := cfg.string (key ++ ":keyfile")
  guard (!cert.isEmpty && !secret.isEmpty)
  return (cert, secret)

def identity (cfg : Layers) (u : URL) : Option (String × String) := do
  guard (u.scheme == "https")
  let key ← (keys u).find? fun k => (authorization cfg k).isSome || (certificate cfg k).isSome
  certificate cfg key

def select (cfg : Layers) : List String → Option (String × String)
  | [] => none
  | key :: rest =>
    match authorization cfg key with
    | some value => some (key, value)
    | none => if (certificate cfg key).isSome then none else select cfg rest

def registry (cfg : Layers) : Option URL := Address.parse (cfg.string "registry")

/-- Scope fallback for direct registry requests requires a matching origin.
    Redirects may only keep credentials on direct matches. -/
def candidates (cfg : Layers) (u : URL) : List String :=
  keys u ++ match registry cfg with
    | some base => if sameOrigin u base then keys base else []
    | none => []

def scopedOrigin (cfg : Layers) (u : URL) : Bool :=
  (registry cfg).any (sameOrigin u) || priority.any fun source =>
    (cfg.atSource source).bindings.any fun (key, _) =>
      key.startsWith "@" && key.endsWith ":registry" &&
        (Address.parse (cfg.string key)).any (sameOrigin u)

def headers (cfg : Layers) (u : URL) : Headers :=
  let auth := (select cfg (candidates cfg u)).toList.map fun (_, value) => ("authorization", value)
  let otp := cfg.string "otp"
  if otp.isEmpty || !scopedOrigin cfg u then auth else auth ++ [("npm-otp", otp)]

def attach (cfg : Layers) (req : Request) : Request :=
  let clean := req.headers.filter (fun h => !ResponseCache.sensitive h.1)
  let extra := ((Address.parse req.url).map (headers cfg)).getD []
  {req with headers := clean ++ extra}

def forward (cfg : Layers) (source dest : URL) (fields : Headers) : Headers :=
  let permitted := (select cfg (keys dest)).map Prod.snd
  fields.filter fun (key, value) =>
    !ResponseCache.sensitive key ||
      (sameOrigin source dest && ((key == "authorization" && permitted == some value) ||
        (key == "npm-otp" && scopedOrigin cfg dest && value == cfg.string "otp")))

end Vnpm.Registry.Credentials
