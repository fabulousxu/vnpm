import Vnpm.Api.Request
import Vnpm.Registry.Membership

namespace Vnpm.Api.Membership

open Registry.Membership Request

structure Arg where
  tag : String
  text : String := ""
  deriving Repr, DecidableEq

def Arg.read : Json → Except Error Arg
  | .arr [.str "string",.str s] => .ok ⟨"string",s⟩
  | .str tag =>
    if ["object","array","error","badObject","function","null","undefined","number","boolean","any"].contains tag
    then .ok ⟨tag,""⟩ else .error invalid
  | _ => .error invalid

def Arg.label (a : Arg) := if a.tag == "undefined" then "null" else a.tag

def Arg.objectLike (a : Arg) :=
  ["object","null","array","error","badObject"].contains a.tag

def expect (a : Arg) (index : Nat) (what : String) (kinds : List String) : Except Error Unit :=
  if a.tag == "badObject" then .error (typeError "thingy.hasOwnProperty is not a function")
  else if kinds.contains a.label then .ok ()
  else .error (typeError s!"Argument #{index}: Expected {what} but got {a.label}" "EINVALIDTYPE")

def string (a : Arg) (index : Nat) (both := false) : Except Error String := do
  expect a index (if both then "string or string" else "string") ["string"]
  return a.text

def object (a : Arg) (index : Nat) := expect a index "object" ["object"]

def orgSet (org user role options : Arg) (empty : Bool) : Except Error Plan := do
  let overload := role.objectLike && empty
  let opts := if overload then role else options
  let r := if overload then (⟨"undefined",""⟩ : Arg) else role
  let name ← string org 1 true
  let member ← string user 2 true
  expect r 3 "string or null" ["string","null"]
  object opts 4
  segment (strip name)
  let roleValue : Value := if overload then .missing else .argument 2
  return {
    path := Org.path name, options := if overload then 2 else 3, method := some .put
    body := [("user",.literal (.str (strip member))),("role",roleValue)] }

def orgRemove (org user options : Arg) : Except Error Plan := do
  let name ← string org 1
  let member ← string user 2
  object options 3
  segment (strip name)
  return {
    path := Org.path name, options := 2, method := some .delete, reply := .ignore
    body := [("user",.literal (.str (strip member)))] }

def orgList (org options : Arg) : Except Error Plan := do
  let name ← string org 1
  object options 2
  segment (strip name)
  return {path := Org.path name, options := 1, reply := .pairs}

def split (arg : Arg) : Except Error (Arg × Arg) := do
  if arg.tag == "null" then throw (typeError "Cannot read properties of null (reading 'match')")
  if arg.tag != "string" && arg.tag != "undefined" then throw (typeError "entity.match is not a function")
  let missing := (⟨"undefined",""⟩ : Arg)
  let org :: parts := arg.text.splitOn ":" | return (missing,missing)
  let team := String.intercalate ":" parts
  if org.isEmpty || parts.isEmpty || team.toList.any (fun c => ['\n','\r','\u2028','\u2029'].contains c)
    then return (missing,missing)
  return (⟨"string",if org == "@" then org else strip org⟩,⟨"string",team⟩)

def entity (arg opts : Arg) : Except Error Entity := do
  let (scope,group) ← split arg
  let org ← string scope 1
  let name ← string group 2
  object opts 3
  segment org
  segment name
  return ⟨org,name⟩

def teamChange (op : Team) (e : Entity) : Plan :=
  let (path,change) := op.request e ""
  let body : List (String × Value) := match op with
    | .create => [("name",.literal (.str e.team)),("description",.option "description")]
    | .destroy => []
    | .add | .remove => [("user",.argument 0)]
  let reply := match op with
    | .destroy | .remove => Reply.ignore
    | .create | .add => Reply.json
  {path, options := if op.members then 2 else 1, method := some change.method, scope := some e.org,
   body, reply}

def teamList (path : String) : Plan :=
  {path,options := 1,query := some (.obj [("format",.str "cli")]),reply := .items}

def operation (name : String) (args : List Arg) (empty : Bool) : Except Error Plan := do
  match name,args with
  | "org.set",[org,user,role,opts] => orgSet org user role opts empty
  | "org.rm",[org,user,opts] => orgRemove org user opts
  | "org.ls",[org,opts] => orgList org opts
  | "team.create",[raw,opts] => return teamChange .create (← entity raw opts)
  | "team.destroy",[raw,opts] => return teamChange .destroy (← entity raw opts)
  | "team.add",[_,raw,opts] => return teamChange .add (← entity raw opts)
  | "team.rm",[_,raw,opts] => return teamChange .remove (← entity raw opts)
  | "team.lsTeams",[raw,opts] => do
    let scope ← string raw 1
    object opts 2
    segment scope
    return teamList (teams scope)
  | "team.lsUsers",[raw,opts] => return teamList ((← entity raw opts).path ++ "/user")
  | "team.edit",[] => throw {message := "edit is not implemented yet"}
  | _,_ => throw invalid

def plan : Json → Result
  | .arr [.str name,.arr args,.bool empty] => do
    let inputs ← args.mapM Arg.read
    return (← operation name inputs empty).json
  | _ => .error invalid

end Vnpm.Api.Membership
