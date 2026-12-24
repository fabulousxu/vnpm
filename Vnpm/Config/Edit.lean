import Vnpm.Config.Ini
import Vnpm.Config.Defaults
import Vnpm.Config.Url

namespace Vnpm.Config.Edit

/-- Only file-backed sources can be targeted by a mutation. -/
inductive Location where
  | user | project | global
  deriving BEq, Repr, DecidableEq

def Location.source : Location → Source
  | .user => .user
  | .project => .project
  | .global => .global

/-- The two flatteners update one object in source order. A higher
    "global=false" clears the flag, but does not undo an earlier
    assignment to the location field. -/
structure Destination where
  isGlobal : Bool := false
  target : Value := .text "user"
  deriving Repr, BEq

def Destination.step (state : Destination) (key : String) (v : Value) : Destination :=
  if key == "global" then
    if v.truthy then ⟨true,.text "global"⟩ else {state with isGlobal := false}
  else if key == "location" then
    if state.isGlobal then ⟨true,.text "global"⟩ else ⟨v == .text "global",v⟩
  else state

def Destination.layer (state : Destination) (layer : Layer) : Destination :=
  layer.bindings.reverse.foldl (fun acc p => acc.step p.1 p.2) state

def destination (cfg : Layers) : Destination :=
  priority.reverse.foldl (fun acc src => acc.layer (cfg.atSource src)) {}

def file? : Value → Option Location
  | .text "user" => some .user
  | .text "project" => some .project
  | .text "global" => some .global
  | _ => none

def nonFile? : Value → Option Source
  | .text "cli" => some .cli
  | .text "env" => some .env
  | .text "default" => some .defaults
  | .text "builtin" => some .builtin
  | _ => none

def invalidLocation (v : Value) : String :=
  if v.noPrimitive then "Cannot convert object to primitive value"
  else "invalid config location param: " ++ v.render

def Location.permissions (whereTo : Location) : IO.FileRight :=
  let rw : IO.AccessRight := { read := true, write := true }
  if whereTo == .user then { user := rw } else { user := rw, group := rw, other := rw }

/-- Split only the first '=' of an inline assignment. A separate value
    consumes one argument even when that argument also contains '='.
    Trim both fields before grouping duplicate keys. -/
def pairs : List String → List (String × String)
  | [] => []
  | arg :: rest =>
    match arg.splitOn "=" with
    | key :: v :: vs =>
      (JS.trim key, JS.trim (String.intercalate "=" (v :: vs))) :: pairs rest
    | _ => (JS.trim arg, JS.trim (rest.headD "")) :: pairs rest.tail
termination_by args => args.length
decreasing_by all_goals simp <;> omega

def keyValues (args : List String) : List (String × String) :=
  (Json.object ((pairs args).map fun (k, v) => (k, .str v))).fields.map fun (k, v) =>
    (k, v.string?.getD "")

def remove (entries : Json.Fields) (keys : List String) : Json.Fields :=
  entries.filter fun (key, _) => !keys.contains key

def assign (entries : Json.Fields) (key value : String) : Json.Fields :=
  if value.isEmpty then remove entries [key] else Json.put key (.str value) entries

def keyError? (key : String) : Option String :=
  let base := (key.splitOn ":").getLast?.getD key
  if (kinds.lookup base).isNone && !registryKeys.contains base then
    some s!"`{base}` is not a valid npm option"
  else if let some message := deprecated.lookup base then
    some s!"The `{base}` option is deprecated, and cannot be set in this way{message}"
  else none

def setFields (entries : Json.Fields) (changes : List (String × String)) :
    Except String Json.Fields :=
  match changes.findSome? (fun p => keyError? p.1) with
  | some reason => .error reason
  | none => .ok (changes.foldl (fun acc p => assign acc p.1 p.2) entries)

inductive Operation where
  | set (changes : List (String × String))
  | delete (keys : List String)
  deriving Repr, BEq

def edit (doc : Ini.Document) (operation : Operation) : Except String Ini.Document := do
  let entries ← match operation with
    | .delete keys => pure (remove doc.entries keys)
    | .set changes => setFields doc.entries changes
  return { doc with entries }

end Vnpm.Config.Edit
