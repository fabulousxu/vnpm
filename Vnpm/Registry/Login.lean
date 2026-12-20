import Vnpm.Registry.Account
import Vnpm.Registry.Mfa
import Vnpm.Registry.Membership

namespace Vnpm.Registry.Login

open Config Address

def registry (cfg : Layers) : String :=
  let scope := cfg.string "scope"
  let selected := cfg.string (scope ++ ":registry")
  if scope.isEmpty || selected.isEmpty || (cfg.read .cli "registry").isSome then cfg.string "registry"
  else selected

def validScope (scope : String) : Bool :=
  scope.isEmpty || (scope.startsWith "@" && scope.length > 1 && Package.Name.urlSafe (scope.drop 1).toString)

structure Target where
  base : String
  url : URL
  key : String
  scope : String

/-- A registry without a trailing slash on a non-root path must not
    silently broaden a login to the parent directory. -/
def target (cfg : Layers) : Option Target := do
  let base := registry cfg
  guard (registry (cfg.set .project {}) == base)
  let url ← Address.parse base
  guard (Oidc.secure url && Mfa.trusted cfg url && url.query.isEmpty && !base.contains '#')
  let scope := cfg.string "scope"
  guard (validScope scope && (cfg.set .project {}).string "scope" == scope)
  guard (url.path.endsWith "/" && !url.path.contains '%' && !url.path.contains "${")
  let key ← Auth.scope? base
  guard (key == "//" ++ url.host ++ url.path)
  return ⟨base,url,key,scope⟩

def Target.message (t : Target) : String :=
  "Logged in" ++ (if t.scope.isEmpty then "" else " to scope " ++ t.scope) ++ " on " ++ t.base ++ "."

def Target.erase (t : Target) : List String :=
  "_token" :: ["always-auth","_password","username"].map (t.key ++ ":" ++ ·)

def Target.update (t : Target) (doc : Ini.Document) (token : String) : Ini.Document :=
  let entries := Edit.remove doc.entries t.erase
  let entries := Json.put (t.key ++ ":_authToken") (.str token) entries
  let entries := if t.scope.isEmpty then entries else Json.put (t.scope ++ ":registry") (.str t.base) entries
  {doc with entries}

/-- Only a string that round-trips as one literal credential is eligible
    for persistence. In particular a server cannot supply an env expansion. -/
def usable (token : String) : Bool :=
  Oidc.usable token && !token.contains "${" && !["true","false","null"].contains token

def Target.content (t : Target) (doc : Ini.Document) (token : String) : Option String := do
  guard (usable token)
  let data := Ini.encode (t.update doc token)
  let parsed := Ini.decode data
  guard ((parsed.entries.lookup (t.key ++ ":_authToken")).bind Json.string? == some token)
  guard (t.scope.isEmpty || (parsed.entries.lookup (t.scope ++ ":registry")).bind Json.string? == some t.base)
  return data

def persist {m : Type → Type} [Monad m] (dry offline : Bool) (t : Target)
    (doc : Ini.Document) (token : String) (save : String → m Unit) : m Bool := do
  if dry || offline then return false
  let some text := t.content doc token | return false
  save text
  return true

def username (value : String) : Option String := Id.run do
  if value != value.toLower then return some "Name must be lowercase"
  if !Package.Name.urlSafe value then return some "Name may not contain non-url-safe chars"
  if value.startsWith "." then return some "Name may not start with \".\""
  if value.length > 214 then return some "Name length must be less than or equal to 214 characters long"
  if value.contains '\'' then return some "Name may not contain illegal character \"'\""
  return none

def path (name : String) : String := "/-/user/org.couchdb.user:" ++ Membership.component name

def couch (name password stamp : String) : Json :=
  .obj [("_id",.str ("org.couchdb.user:" ++ name)),("name",.str name),("password",.str password),
    ("type",.str "user"),("roles",.arr []),("date",.str stamp)]

def extra (data : Json) : Json.Fields :=
  data.fields.filter fun (key,_) => !["_id","name","password","type","date","roles","__proto__"].contains key

def merge (name password stamp : String) (data : Json) : Json :=
  .obj ([("_id",.str ("org.couchdb.user:" ++ name)),("name",.str name),("password",.str password),
    ("type",.str "user"),("roles",data.get "roles" (.arr [])),("date",.str stamp)] ++ extra data)

def revision (name : String) (data : Json) : Option String := do
  let rev := data.text "_rev"
  guard (Membership.resource rev && rev.toList.all fun c => c.isAlphanum || "-_.".contains c)
  guard ((data.get "name" (.str name)).string? == some name &&
    (data.get "_id" (.str ("org.couchdb.user:" ++ name))).string? == some ("org.couchdb.user:" ++ name))
  return rev

def basic (cfg : Layers) (url : URL) (name password : String) : Layers :=
  let key := "//" ++ url.host ++ url.path
  let cli := cfg.atSource .cli
  let value := Binary.base64 (name ++ ":" ++ password).toUTF8
  cfg.set .cli {cli with bindings :=
    (key ++ ":_authToken",.text "") :: (key ++ ":_auth",.text value) :: cli.bindings}

end Vnpm.Registry.Login
