import Vnpm.Registry.DistTag

namespace Vnpm.Registry.Membership

def strip (s : String) := (s.dropPrefix "@").toString

def displayName (s : String) :=
  if s.startsWith "~" then (s.drop 1).toString else strip s

def component := DistTag.component

def resource (name : String) : Bool := !name.isEmpty && name != "." && name != ".."

inductive Role where
  | owner | admin | developer
  deriving Repr, DecidableEq

def Role.parse : String → Option Role
  | "owner" => some .owner
  | "admin" => some .admin
  | "developer" | "" => some .developer
  | _ => none

def Role.text : Role → String
  | .developer => "developer"
  | .admin => "admin"
  | .owner => "owner"

inductive Org where
  | list (user : String)
  | add (user : String) (role : Role)
  | remove (user : String)
  deriving Repr, DecidableEq

def Org.path (org : String) := "/-/org/" ++ component (strip org) ++ "/user"

def Org.change : Org → Option Submit.Change
  | .list _ => none
  | .add user role => some (Submit.json .put (.obj [("user",.str (strip user)),("role",.str role.text)]))
  | .remove user => some (Submit.json .delete (.obj [("user",.str (strip user))]))

/-- The list used for a removal summary must be fetched after DELETE. -/
def Org.execute {m : Type → Type} [Monad m] (op : Org) (dry : Bool) (read : Unit → m Json)
    (write : Submit.Change → m Json) : m (Option Json) := do
  let some change := op.change | return some (← read ())
  if dry then return none
  let data ← write change
  match op with
  | .remove _ => return some (← read ())
  | _ => return some data

def roster (doc : Json) : Json.Fields :=
  match doc with
  | .obj _ | .arr _ => (Package.Update.entries doc).filter fun (k,v) => k != "__proto__" && v != .null
  | _ => []

def filtered (rows : Json.Fields) (user : String) : Json.Fields :=
  if user.isEmpty then rows else
    match (rows.lookup user).filter Package.Update.truthy with
    | some role => [(user,role)]
    | none => []

structure Entity where
  org : String
  team : String
  deriving Repr, DecidableEq

def splitEntity (s : String) : Option Entity := do
  let org :: parts := s.splitOn ":" | none
  guard (!org.isEmpty && !parts.isEmpty && !s.contains '\n' && !s.contains '\r')
  return ⟨if org == "@" then org else strip org,String.intercalate ":" parts⟩

def Entity.safe (e : Entity) := resource e.org && resource e.team

def Entity.path (e : Entity) :=
  "/-/team/" ++ component e.org ++ "/" ++ component e.team

def teams (org : String) := "/-/org/" ++ component org ++ "/team"

inductive Team where
  | create | destroy | add | remove
  deriving Repr, DecidableEq

def Team.parse : String → Option Team
  | "create" => some .create
  | "destroy" => some .destroy
  | "add" => some .add
  | "rm" => some .remove
  | _ => none

def Team.verb : Team → String
  | .create => "created"
  | .destroy => "deleted"
  | .add => "added"
  | .remove => "removed"

def Team.members (op : Team) := op == .add || op == .remove

def Team.request (op : Team) (e : Entity) (user : String) : String × Submit.Change :=
  match op with
  | .create => (teams e.org, Submit.json .put (.obj [("name",.str e.team)]))
  | .destroy => (e.path, {method := .delete})
  | .add => (e.path ++ "/user", Submit.json .put (.obj [("user",.str user)]))
  | .remove => (e.path ++ "/user", Submit.json .delete (.obj [("user",.str user)]))

def Team.plan (op : Team) (e : Entity) (user : String) (dry : Bool) : Option (String × Submit.Change) :=
  if dry || !e.safe then none else some (op.request e user)

def listing (entity : String) : Option (String × Bool) := do
  if let some e := splitEntity entity then
    if !e.team.isEmpty then
      guard e.safe
      return (e.path ++ "/user?format=cli",true)
  guard (resource entity)
  return (teams entity ++ "?format=cli",false)

def values (doc : Json) : List Json :=
  let items := match doc with
    | .arr xs => xs
    | _ => doc.fields.map Prod.snd
  (items.filter (· != .null)).mergeSort fun a b =>
    Utf16.units (Inspect.asString a) ≤ Utf16.units (Inspect.asString b)

/-- A complete JSON value is required for membership changes. For list
    endpoints npm's JSON stream can also be empty, with no member events. -/
def stream (text : String) : Except String Json := do
  if text.trimAscii.isEmpty then return .obj []
  if let .ok j := Json.parse text then return j
  let data := text.toList
  let start := data.takeWhile Char.isWhitespace
  let rest := data.drop start.length
  let word := match rest.head? with
    | some 'n' => "null"
    | some 'f' => "false"
    | some 't' => "true"
    | _ => ""
  let good := ((rest.zip word.toList).takeWhile fun (a,b) => a == b).length
  if let some c := rest[good]? then
    throw ("Unexpected " ++ Json.quote (String.singleton c) ++ " at position " ++
      toString (start.length + good) ++ " in state STOP")
  throw "Incomplete registry response"

end Vnpm.Registry.Membership
