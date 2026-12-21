import Vnpm.Audit.RegistrySignature
import Vnpm.Registry.Mfa
import Vnpm.Config.Paths
import Vnpm.Data.JsonError

namespace Vnpm.Audit.Trust

open Config Registry Signatures

structure Source where
  base : String
  url : Address.URL
  target : String
  deriving Repr, BEq

def keyPath (u : Address.URL) :=
  u.host ++ (u.path.dropSuffix "/").toString ++ "/keys.json"

def trusted (cfg : Layers) (u : Address.URL) :=
  Mfa.trusted cfg u && Oidc.secure u && u.query.isEmpty &&
    !(u.scheme == "https" && cfg.get "strict-ssl" == some (.flag false))

def source (cfg : Layers) (base : String) : Except Error Source := do
  let some u := Address.parse base |
    throw {code := "ERR_INVALID_URL",message := "Invalid signature registry"}
  if base.contains '#' || !trusted cfg u then
    throw {code := "EUNSAFEREGISTRY",message := "Signature verification requires a trusted registry"}
  return ⟨base,u,keyPath u⟩

def cachePath (cfg : Layers) (project : String) : Option String := do
  let (layer,_) ← cfg.find "cache"
  let path := cfg.string "cache"
  guard (layer != .project && path.startsWith "/" && path != "/" && Path.absolute "/" path == path)
  let cache := Path.absolute path "_tuf"
  guard (project == "/" || !(Path.ancestors cache).contains project)
  return cache

def badTarget : Error := {code := "ETUFTARGET",message := "Unexpected TUF verification response"}

inductive Decision where
  | verified (ring : List Key)
  | unlisted
  deriving Repr, BEq

/-- Only a confirmed absent target permits a direct fetch. In particular,
    an empty but authenticated list remains authoritative. -/
def decode (s : Source) (row : Json) : Except Error Decision := do
  if row.text "target" != s.target then throw badTarget
  match row.text "status" with
  | "verified" =>
    let some text := (row.get "text").string? | throw badTarget
    let .ok doc := Json.parse text | throw {code := "",message := JsonError.describe text false}
    return .verified (← keys true doc)
  | "unlisted" => return .unlisted
  | _ => throw badTarget

def decodeAll : List Source → List Json → Except Error (List (Source × Decision))
  | [],[] => .ok []
  | s :: ss, x :: xs => do
    let item ← decode s x
    return (s,item) :: (← decodeAll ss xs)
  | _,_ => .error badTarget

def endpoint (s : Source) := Http.joinUrl s.base "/-/npm/v1/keys"

def authority {m : Type → Type} [Pure m] (s : Source) (decision : Decision)
    (read : String → m (List Key)) : m (List Key) :=
  match decision with
  | .verified ks => pure ks
  | .unlisted => read (endpoint s)

end Vnpm.Audit.Trust
