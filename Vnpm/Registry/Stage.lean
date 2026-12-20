import Vnpm.Registry.Submit
import Vnpm.Data.Form
import Vnpm.Data.Uuid
import Vnpm.Package.Update

namespace Vnpm.Registry.Stage

def listPath (page : Nat) (filter : Option String) : String :=
  "/-/stage?page=" ++ toString page ++ "&perPage=100" ++
    (filter.map (fun name => "&package=" ++ Form.encode name)).getD ""

def items (res : Json) : Except String (Array Json) :=
  if res == .null then .error "Cannot read properties of null (reading 'items')" else
    match res.get? "items" with
    | none => .error "res.items is not iterable (cannot read property undefined)"
    | some .null => .error "res.items is not iterable (cannot read property null)"
    | some (.arr xs) => .ok xs.toArray
    | some (.str s) => .ok (s.toList.map fun c => Json.str (String.singleton c)).toArray
    | _ => .error "Spread syntax requires ...iterable[Symbol.iterator] to be a function"

def limit (res : Json) : Option Nat :=
  match res.get? "total" with
  | some .null | some (.bool false) => some 0
  | some (.bool true) => some 1
  | some (.num n) =>
    if n.mantissa ≤ 0 then some 0
    else if n.exponent ≥ (toString n.mantissa).length then some 1
    else some ((n.mantissa.toNat + 10^n.exponent - 1) / 10^n.exponent)
  | some (.str s) => s.trimAscii.toString.toNat?
  | _ => none

def finished (size count : Nat) (total : Option Nat) :=
  count < 100 || total.any (size ≥ ·)

def append (acc page : Array Json) (total : Option Nat) : Array Json × Bool :=
  let data := acc ++ page
  (data,finished data.size page.size total)

def empty : Option String → String
  | none => "No staged packages found."
  | some s => "No staged versions of package name \"" ++ s ++ "\"."

def names := ["id","packageName","version","status","tag","createdAt","actor","actorType","shasum"]

def fields (item : Json) : Json.Fields :=
  let actor := if Package.Update.truthy (item.get "actorType") then
      let who := ((item.get? "actor").map Inspect.asString).getD "undefined"
      Json.str (who ++ " (" ++ Inspect.asString (item.get "actorType") ++ ")")
    else item.get "actor"
  let known := [("id",item.get "id"),("package name",item.get "packageName"),("version",item.get "version"),
    ("status",item.get "status"),("tag",item.get "tag"),("date staged",item.get "createdAt"),
    ("staged by",actor),("shasum",item.get "shasum")]
  (Json.object (known ++ (Package.Update.entries item).filter (!names.contains ·.1))).fields

def path (id : String) := "/-/stage/" ++ id

inductive Decision where
  | approve | reject
  deriving Repr, DecidableEq

def Decision.notice (id : String) : Decision → String
  | .approve => "Approving staged package " ++ id
  | .reject => "Rejecting staged package " ++ id

def Decision.message (id : String) : Decision → String
  | .approve => "Staged package " ++ id ++ " approved and published successfully."
  | .reject => "Staged package " ++ id ++ " has been rejected."

def Decision.request (id : String) (dry : Bool) (choice : Decision) : Option (String × Submit.Change) :=
  if dry || !Uuid.valid id then none else
    match choice with
    | .approve => some (path id ++ "/approve",{method := .post})
    | .reject => some (path id,{method := .delete})

end Vnpm.Registry.Stage
