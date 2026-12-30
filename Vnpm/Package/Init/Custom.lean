import Vnpm.Package.Init.Prompt
import Vnpm.Config.Display

namespace Vnpm.Package.Init.Custom

open Update Config

/-- The JS module may edit its input as well as return an object. Only
    non-null own values replace fields in the edited input. -/
def put (data : Json) (pair : String × Json) : Json :=
  match pair.2 with
  | .null => data
  | v => data.set pair.1 v

structure Output where
  edited : Json
  exported : Json
  quiet : Bool := false

def Output.draft (o : Output) : Json := o.exported.fields.foldl put o.edited

def keepExplicit (exported data : Json) (key : String) : Json :=
  if truthy (exported.get key) then data else data.erase key

/-- init-package-json checks the exports after normalization. In particular
    a missing author or license must not be inherited from a prior file. -/
def cleanup (exported normalized : Json) : Json :=
  let licensed := keepExplicit exported normalized "license"
  let people := keepExplicit exported licensed "author"
  if truthy (people.get "description") then people
  else people.assign "description" (exported.get? "description")

/-- One frame per Object.keys snapshot. Consume a key only after its
    value is settled. A callback can itself return a prompt or an object. -/
abbrev Stack := List (List String)

inductive Action where
  | read (key : String) (rest : Stack)
  | leave (rest : Stack)
  | finish
  deriving Repr, BEq

def next : Stack → Action
  | [] | [[]] => .finish
  | [] :: rest => .leave rest
  | (k :: ks) :: rest => .read k (ks :: rest)

structure Question where
  label : Option String := none
  fallback : Option Json := none
  transform : Option Json := none
  deriving Repr, BEq

/-- The host retains function identities, sending only their slot numbers. -/
def Question.add (q : Question) (arg : Json) : Question :=
  match arg with
  | .str s =>
    if (q.label.getD "").isEmpty then {q with label := some s}
    else {q with fallback := some arg}
  | .arr [label, value, fn] =>
    { label := if truthy label then label.string? else q.label
      fallback := if truthy value then some value else q.fallback
      transform := if fn == .null then q.transform else some fn }
  | _ => q

def question (args : List Json) : Question := args.foldl Question.add {}

/-- Prompt replies are passed verbatim to the optional transform. The
    stock name, version and license checks belong to the stock template. -/
def Question.render (q : Question) (key : String) (defaultValue : Json) :
    Except String Prompt.Question := do
  let label := (q.label.getD key) ++ ":"
  let d := q.fallback.getD defaultValue
  let fallback ← match d with
    | .null => pure ""
    | .str s => pure s
    | .num _ => pure d.render
    | _ => throw "default value must be string or number"
  return ⟨"",label,fallback⟩

/-- A running template may use config.set and delete. Keep its JavaScript
    values in the host, including undefined, functions and mutable objects.
    An edited source shadows only that source until the module finishes. -/
abbrev Edits := List ((Source × String) × Option Nat)

def readAt (cfg : Layers) (edits : Edits) (key : String) (src : Source) : Option Json := do
  match edits.lookup (src, key) with
  | some none => none
  | some (some index) => return .arr [.str "slot",.num index]
  | none =>
    let v ← cfg.read src key
    match v with
    | .undefined => return .arr [.str "value"]
    | .infinity => return .arr [.str "number", .str "Infinity"]
    | .negativeInfinity => return .arr [.str "number", .str "-Infinity"]
    | _ =>
      let data := (cfg.atSource src).asJson key src
      let kind := if key == "before" && data != .null then "date" else "value"
      return .arr [.str kind,data,.str src.label]

def findValue (cfg : Layers) (edits : Edits) (key : String) (sources : List Source) :
    Option (Source × Json) :=
  sources.findSome? fun src => (readAt cfg edits key src).map (src, ·)

/-- Only requested settings cross the channel. Invalid locations fail in
    the caller before any write or lookup on another layer. -/
def query (cfg : Layers) (edits : Edits) (method key : String) (where_ : Json)
    (handle : Option Nat) : Edits × Json := Id.run do
  let all := where_ == .null && method == "get"
  let label := where_.string?.getD "null"
  let src := priority.find? (·.label == label)
  if !all && ["get","set","delete"].contains method && src.isNone then
    return (edits,.arr [.str "error", .str ("invalid config location param: " ++ label)])
  if method == "set" || method == "delete" then
    let some level := src | return (edits,.arr [.str "error",.str "Missing config source"])
    let value := if method == "delete" then none else handle
    return (((level,key),value) :: edits, .arr [.str "value"])
  let hit := findValue cfg edits key (if all || method != "get" then priority else src.toList)
  let response := match method with
    | "find" => .arr [.str "value", (hit.map (fun h => Json.str h.1.label)).getD .null]
    | "isDefault" => .arr [.str "value", .bool ((hit.map Prod.fst) == some .defaults)]
    | _ => (hit.map Prod.snd).getD (.arr [.str "value"])
  return (edits, response)

end Vnpm.Package.Init.Custom
