import Vnpm.Package.Extensions
import Vnpm.Package.Update
import Vnpm.Data.Inspect

namespace Vnpm.Registry.Profile

open Package.Update

def endpoint := "/-/npm/v1/user"

def known := ["name","email","two-factor auth","fullname","homepage","github","created","updated"]

def writable := ["email","password","fullname","homepage","github"]

def protectedField (k : String) : Bool :=
  ["password","_password","_auth","_authtoken","authtoken","token","recovery_codes","recoverycodes"].contains
    k.toLower

/-- The profile view is never an enrollment channel. Omit credentials
    and setup secrets even if a server includes them in a GET. -/
def visible (info : Json) : Json :=
  match info with
  | .obj rows => .obj (rows.filterMap fun (key,v) =>
      if protectedField key || (key == "cidr_whitelist" && !truthy v) then none
      else if key == "tfa" then
        match v with
        | .str raw => if raw.startsWith "otpauth:" then none else some (key,v)
        | .arr _ => none
        | .obj values => some (key,.obj (values.filter fun (name,_) =>
            !protectedField name && name.toLower != "secret"))
        | _ => some (key,v)
      else some (key,v))
  | _ => info

def mode (info : Json) : Option Json :=
  let tfa := info.get "tfa"
  if truthy tfa && !truthy (tfa.get "pending") then tfa.get? "mode" else some (.str "disabled")

def string (value : Option Json) : String :=
  (value.map Inspect.asString).getD "undefined"

def item (value : Option Json) : String :=
  match value with
  | none | some .null => ""
  | some v => Inspect.asString v

private def rawValue (info : Json) (key : String) : String :=
  let val := ((entries info).lookup key).getD .null
  if truthy val then Inspect.asString val else ""

def column (info : Json) (key : String) (join : Bool) : String := Id.run do
  if key == "two-factor auth" then return if join then item (mode info) else string (mode info)
  if key == "tfa" || key == "email_verified" then return ""
  if key == "__proto__" then return "[object Object]"
  if Package.Extensions.inherited key then
    let fn := if key == "constructor" then "Object" else key
    return "function " ++ fn ++ "() { [native code] }"
  let raw := rawValue info key
  if key == "email" then
    return raw ++ (if truthy (info.get "email_verified") then " (verified)" else "(unverified)")
  return raw

def query (args : List String) : List String :=
  ((String.intercalate "," args).splitOn ",").filter (!·.trimAscii.isEmpty)

def order (info : Json) : List String :=
  let rest := (entries info).filter fun (k,_) =>
    !known.contains k && !Package.Extensions.inherited k && k != "tfa" && k != "email_verified"
  (Json.object (known.map (·,Json.null) ++ rest)).fields.map Prod.fst

def lines (info : Json) (args : List String) (tab : Bool) : List String :=
  if !args.isEmpty then [String.intercalate "\t" ((query args).map fun key => column info key true)]
  else if tab then (entries info).map fun (k,v) =>
    k ++ "\t" ++ (if k == "tfa" then string (mode info) else Inspect.asString v)
  else (order info).map fun key => key ++ ": " ++ column info key false

inductive Edit where
  | password
  | field (name text : String)
  deriving Repr, BEq

def parse (args : List String) : Except String Edit := do
  let key := (args.headD "").toLower.trimAscii.toString
  if key == "password" then
    if !args.tail.isEmpty then
      throw "npm profile set password\nDo not include your current or new passwords on the command line."
    return .password
  if args.tail.isEmpty then throw "npm profile set <prop> <value>"
  unless writable.contains key do
    throw ("\"" ++ key ++ "\" is not a property we can set. Valid properties are: " ++
      String.intercalate ", " writable)
  return .field key (String.intercalate " " args.tail)

structure Update where
  key : String
  value : Json
  secrets : List String := []

def changePassword (old new confirmation : String) : Option Update :=
  if !old.isEmpty && !new.isEmpty && new == confirmation then
    some ⟨"password",.obj [("old",.str old),("new",.str new)],[old,new]⟩
  else none

def normalize : Json → Json
  | .str "" => .null
  | value => value

def field (old : Json) (op : Update) (key : String) : Option Json :=
  if key == op.key then some (normalize op.value)
  else if key == "password" then none
  else (old.get? key).map normalize

/-- Reconstruct only the writable fields, in protocol order, from the
    latest read. Never replay a server-provided password. -/
def body (old : Json) (op : Update) : Json :=
  .obj (writable.filterMap fun key => (field old op key).map (key,·))

def shown (key : String) (reply : Json) : Option Json :=
  let value := reply.get? key
  if key != "password" then value else
    match value with
    | some .null => some .null
    | _ => none

def applyChange {m : Type → Type} [Monad m] (dry offline : Bool) (prepare : Unit → m Update)
    (get : Unit → m Json) (send : Json → List String → m Json) : m (Option (String × Json)) := do
  if dry || offline then return none
  let op ← prepare ()
  let old ← get ()
  let value ← send (body old op) op.secrets
  return some (op.key,value)

end Vnpm.Registry.Profile
