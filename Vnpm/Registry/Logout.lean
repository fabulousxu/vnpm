import Vnpm.Registry.DistTag
import Vnpm.Registry.Oidc
import Vnpm.Config.Auth

namespace Vnpm.Registry.Logout

open Config Registry.Http

def keys (key scope : String) (isDefault : Bool) : List String :=
  (if scope.isEmpty then [] else [scope ++ ":registry"]) ++
  (if isDefault then ["-authtoken","_authToken","_authtoken","_auth","_password","username"] else []) ++
  ["_authToken","_auth","_password","username","email","certfile","keyfile"].map (key ++ ":" ++ ·)

def clear (doc : Ini.Document) (fields : List String) : Ini.Document :=
  {doc with entries := Edit.remove doc.entries fields}

def origin (cfg : Layers) (key : String) : Option Edit.Location := do
  let (src,_) ← cfg.find key
  Auth.locations.find? fun loc => decide (loc.source = src)

inductive Action where
  | localOnly
  | revoke (token : String)

structure Plan where
  action : Action
  location : Edit.Location
  erase : List String

inductive Problem where
  | missing | ambiguous
  deriving BEq, Repr

/-- Match npm-registry-fetch's logout distinction between generated Basic
    headers and the legacy _auth field, which cannot be logged out here. -/
def method (cfg : Layers) (key : String) : Option (Action × String) := do
  let field := fun name => cfg.string (key ++ ":" ++ name)
  let token := field "_authToken"
  if !token.isEmpty then return (.revoke token, key ++ ":_authToken")
  guard ((field "_auth").isEmpty && !(field "username").isEmpty && !(field "_password").isEmpty)
  return (.localOnly,key ++ ":username")

def path (token : String) := "/-/user/token/" ++ DistTag.component token

/-- The token is part of the resource path as well as the Authorization
    header. Never revoke one credential using a different credential. -/
def authorized (cfg : Layers) (base key token : String) : Bool :=
  Oidc.usable token && token != "." && token != ".." &&
    (Address.parse base).any fun root =>
      Oidc.secure root && root.query.isEmpty && !base.contains '#' &&
      (Address.parse (joinUrl base (path token))).any fun target =>
        Submit.under root target &&
          Credentials.select cfg (Credentials.keys target) == some (key,"Bearer " ++ token)

def plan (cfg : Layers) (base : String) : Except Problem Plan := do
  let some root := Address.parse base | throw .ambiguous
  let some key := (Credentials.keys root).find? (fun k => (method cfg k).isSome ||
    !(cfg.string (k ++ ":_auth")).isEmpty || (Credentials.certificate cfg k).isSome) | throw .missing
  let some (action,name) := method cfg key | throw .missing
  let some location := origin cfg name | throw .ambiguous
  unless Auth.scope? base == some key && key == "//" ++ root.host ++ root.path do throw .ambiguous
  if let .revoke token := action then
    unless authorized cfg base key token do throw .ambiguous
  return ⟨action,location,keys key (cfg.string "scope") (Auth.scope? (cfg.string "registry") == some key)⟩

/-- Do not expose server-provided text or paths that may echo a token.
    Keep only a fixed set of challenges, for the usual login advice. -/
def challenge (r : Response) : String :=
  let raw := (r.headers.lookup "www-authenticate").getD ""
  if ["Basic","Bearer","OTP","otp","ipaddress"].contains raw then raw
  else if raw.isEmpty && r.text.contains "one-time pass" then "OTP" else ""

def perform {m : Type → Type} [Monad m] (dry : Bool) (action : Action)
    (revoke : String → m Unit) (save : Unit → m Unit) : m Unit :=
  if dry then pure () else
    match action with
    | .localOnly => save ()
    | .revoke token => do
      revoke token
      save ()

end Vnpm.Registry.Logout
