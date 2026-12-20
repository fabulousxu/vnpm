import Vnpm.Config.Auth
import Vnpm.Registry.Credentials
import Vnpm.Data.Utf8

namespace Vnpm.Registry.Account

open Config

/-- These variants are deliberately not printable. Reading a config
    entry is distinct from selecting headers for a particular HTTP URL. -/
inductive Method where
  | anonymous
  | bearer (token : String)
  | basic (username password : String)

structure Profile where
  method : Method := .anonymous
  certificate : Bool := false

def decode (data : String) : String × String :=
  let fields := (Utf8.decode (Binary.displayBase64 data)).splitOn ":"
  (fields.headD "",String.intercalate ":" fields.tail)

def method (token user secret encoded : String) : Method :=
  if !token.isEmpty then .bearer token
  else if !user.isEmpty && !secret.isEmpty then .basic user (Utf8.decode (Binary.displayBase64 secret))
  else if !encoded.isEmpty then
    let (name,password) := decode encoded
    .basic name password
  else .anonymous

def atScope (cfg : Layers) (key : String) : Profile :=
  let field := fun name => cfg.string (key ++ ":" ++ name)
  ⟨method (field "_authToken") (field "username") (field "_password") (field "_auth"),
    (Credentials.certificate cfg key).isSome⟩

def profile (cfg : Layers) (base : String) :=
  ((Auth.scope? base).map (atScope cfg)).getD {}

inductive Identity where
  | named (username : String)
  | query
  | missing
  deriving BEq, Repr

def identify (p : Profile) : Identity :=
  match p.method with
  | .basic username _ =>
    if !username.isEmpty then .named username else if p.certificate then .query else .missing
  | .bearer _ => .query
  | .anonymous => if p.certificate then .query else .missing

def lookup {m : Type → Type} [Monad m] (p : Profile) (read : Unit → m Json) : m (Option String) :=
  match identify p with
  | .named name => pure (some name)
  | .missing => pure none
  | .query => do return ((← read ()).get "username").string?

def available (cfg : Layers) (base : String) : Bool :=
  identify (profile cfg base) != .missing

end Vnpm.Registry.Account
