import Vnpm.Registry.Membership

namespace Vnpm.Registry.Owner

inductive Action where
  | add | remove
  deriving Repr, DecidableEq

def userPath (user : String) := "/-/user/org.couchdb.user:" ++ Membership.component user

def display (value : Json) (key : String) := Inspect.asString (value.get key (.str "undefined"))

def format (owners : Json) : Except String String := do
  if owners.items.isEmpty then
    if let .str s := owners then
      if !s.isEmpty then throw "maintainers.map is not a function"
    if Package.Update.truthy (owners.get "length") then throw "maintainers.map is not a function"
    return "no admin found"
  let mut lines := #[]
  for owner in owners.items do
    if owner == .null then throw "Cannot read properties of null (reading 'name')"
    lines := lines.push (display owner "name" ++ " <" ++ display owner "email" ++ ">")
  return String.intercalate "\n" lines.toList

def account (name : String) (profile : Json) : Json :=
  (Json.obj [("name",.str name)]).assign "email" (profile.get? "email")

inductive Problem where
  | missing | last | mismatch | revision | invalid | notList (action : Action)
  deriving Repr, DecidableEq

def Problem.diagnostic : Problem → String × String
  | .missing => ("","Cannot read properties of null (reading 'name')")
  | .last => ("EOWNERRM","Cannot remove all owners of a package. Add someone else first.")
  | .mismatch => ("EOWNERUNSAFE","Registry returned a different package or user.")
  | .revision => ("EOWNERUNSAFE","Cannot update owners without a valid registry revision.")
  | .invalid => ("EOWNERUNSAFE","Invalid maintainer in registry response.")
  | .notList action =>
    ("", "owners." ++ (if action == .add then "find" else "filter") ++ " is not a function")

def hasName (name : String) (owner : Json) : Bool := owner.text "name" == name

def edit (action : Action) (user : String) (profile : Json) (owners : List Json) :
    Except Problem (Option (List Json)) :=
  if action == .add then
    if owners.any (hasName user) then .ok none else .ok (some (owners ++ [account user profile]))
  else if owners.any (hasName user) then
    let rest := owners.filter fun o => !hasName user o
    if rest.isEmpty then .error .last else .ok (some rest)
  else .ok none

structure Update where
  package : String
  revision : String
  owners : List Json
  deriving Repr, BEq

def validRevision (rev : String) : Bool := Membership.resource rev && Http.safeValue rev

def validName (name : String) : Bool :=
  !name.trimAscii.isEmpty && Http.safeValue name

def invalidList (raw : Json) : Bool := Package.Update.truthy raw && !(raw matches .arr _)

/-- Use the user record only for the requested name. Retain the exact
    maintainer objects of unrelated users, including registry extensions. -/
def plan (action : Action) (user name : String) (profile pkg : Json) : Except Problem (Option Update) :=
  let raw := pkg.get "maintainers"
  let rev := pkg.text "_rev"
  if profile == .null then .error .missing
  else if !(validName user && profile.text "name" == user) then .error .mismatch
  else if invalidList raw then .error (.notList action)
  else if raw.items.any (· == .null) then .error .missing
  else if !raw.items.all (fun o => validName (o.text "name")) then .error .invalid
  else match edit action user profile raw.items with
    | .error err => .error err
    | .ok none => .ok none
    | .ok (some owners) =>
      if !(validName name && pkg.text "_id" == name && (pkg.get "name" (.str name)).string? == some name) then .error .mismatch
      else if validRevision rev then .ok (some ⟨name,rev,owners⟩)
      else .error .revision

def Update.body (u : Update) := Json.obj [
  ("_id",.str u.package),("_rev",.str u.revision),("maintainers",.arr u.owners)]

def Update.path (u : Update) :=
  "/" ++ u.package.replace "/" "%2f" ++ "/-rev/" ++ Membership.component u.revision

def Update.submit (u : Update) (dry : Bool) : Option Submit.Change :=
  if dry then none else some (Submit.json .put u.body)

end Vnpm.Registry.Owner
