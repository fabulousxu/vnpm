import Vnpm.Registry.Membership
import Vnpm.Data.Collate

namespace Vnpm.Registry.Access

open Vnpm.Registry.Membership Http

inductive Setting where
  | visibility (isPublic : Bool)
  | mfa (automation : Option Bool)
  deriving Repr, DecidableEq

def Setting.parse : String → Option Setting
  | "status=public" => some (.visibility true)
  | "status=private" => some (.visibility false)
  | "mfa=none" | "2fa=none" => some (.mfa none)
  | "mfa=publish" | "2fa=publish" => some (.mfa (some false))
  | "mfa=automation" | "2fa=automation" => some (.mfa (some true))
  | _ => none

def Setting.body : Setting → Json
  | .visibility isPublic => .obj [("access",.str (if isPublic then "public" else "restricted"))]
  | .mfa none => .obj [("publish_requires_tfa",.bool false)]
  | .mfa (some enabled) => .obj [("publish_requires_tfa",.bool true),("automation_token_overrides_tfa",.bool enabled)]

def Setting.scoped : Setting → Bool
  | .visibility _ => true
  | _ => false

def Setting.change (s : Setting) (dry : Bool) (req : Package.Spec.Request) : Option Submit.Change :=
  if dry || req.name.isNone || (s.scoped && req.scope?.isNone) then none else some (Submit.json .post s.body)

inductive Permission where
  | read | write
  deriving Repr, DecidableEq

def Permission.parse : String → Option Permission
  | "read-only" => some .read
  | "read-write" => some .write
  | _ => none

def Permission.label : Permission → String
  | .read => "read-only"
  | .write => "read-write"

def translate (v : Json) : Json :=
  match Inspect.asString v with
  | "read" => .str Permission.read.label
  | "write" => .str Permission.write.label
  | _ => v

def outputs (items : Json) : Json.Fields :=
  ((Package.Update.entries items).filter (·.1 != "__proto__")).map fun p => (p.1,translate p.2)

def lines (items : Json.Fields) (only : String) : List String :=
  let selected := items.filter fun p => only.isEmpty || only == p.1
  (Collate.sortBy selected Prod.fst).map fun (name,role) => name ++ ": " ++ Inspect.asString role

def split (raw : String) : Entity :=
  let parts := (strip raw).splitOn ":"
  ⟨parts.headD "",parts[1]?.getD ""⟩

def packageListPath (e : Membership.Entity) : String :=
  if e.team.isEmpty then "/-/org/" ++ component e.org ++ "/package"
  else e.path ++ "/package"

def personal (e : Membership.Entity) := "/-/user/" ++ component e.org ++ "/package"

/-- A failed permission check or network error cannot trigger a retry in
    another namespace. Only HTTP 404 allows the user-level lookup. -/
def afterLookup {m : Type → Type} [Monad m] (e : Membership.Entity) (reply : Outcome)
    (request : String → m Outcome) : m (String × Outcome) := do
  let path := packageListPath e
  if let .ok res := reply then
    if res.status == 404 then return (personal e, ← request (personal e))
  return (path,reply)

def lookup {m : Type → Type} [Monad m] (e : Membership.Entity) (request : String → m Outcome) :
    m (String × Outcome) := do
  afterLookup e (← request (packageListPath e)) request

def packagePath (req : Package.Spec.Request) (resource : String) :=
  "/-/package/" ++ req.escapedName?.getD "undefined" ++ "/" ++ resource

def permissions (e : Membership.Entity) (name : Option String) (op : Option Permission)
    (dry : Bool) : Option Submit.Change := do
  guard (!dry && e.safe)
  let pkg ← name
  let base := Json.obj [("package",.str pkg)]
  match op with
  | some perm => return Submit.json .put (base.set "permissions" (.str perm.label))
  | none => return Submit.json .delete base

end Vnpm.Registry.Access
