import Vnpm.Api.ArbDecision
import Vnpm.Lockfile.YarnTree

namespace Vnpm.Api.ArbYarn
open Lockfile.Yarn ArbDecision

def strings (xs : List String) : Json := .arr (xs.map Json.str)

def assignment (nested : Bool) (fields : List String) :=
  match nested, fields with
  | false,[k,v] => [k,scalar k v]
  | _,_ => fields

/-- Split once on the Lean side. The host can still invoke a custom
    splitter and receives the exact unmodified text in that case. -/
def event (r : Row) : Json :=
  let err := [Json.num r.source.position,Json.num r.source.line,Json.str r.source.content]
  match r.event with
  | .comment => .arr [.str "comment"]
  | .blank => .arr [.str "blank"]
  | .header text => .arr [.str "header",.str text,strings (split text true)]
  | .section name => .arr [.str "section",.str name]
  | .assignment nested text =>
    .arr (.str (if nested then "nested" else "field") :: .str text :: strings (assignment nested (split text false)) :: err)
  | .invalid => .arr (.str "invalid" :: .null :: .null :: err)

def action {α : Type} : Merge α → String
  | .defer => "defer"
  | .append _ => "append"
  | .skip => "skip"
  | .adopt _ => "adopt"
  | .redirect _ => "redirect"

def steps (prior : Option Unit) : Json := .obj [
  ("new",.str (action (route prior none))),
  ("same",.str (action (route prior (some ((),true))))),
  ("different",.str (action (route prior (some ((),false)))))]

inductive Check where
  | found | prior (field : String) | incoming (field : String) | equal (field : String)
  deriving DecidableEq, Repr

def Check.key : Check → String
  | .found => "found"
  | .prior k => "prior:" ++ k
  | .incoming k => "incoming:" ++ k
  | .equal k => "equal:" ++ k

/-- A pair of present fields is decisive, including a disagreement.
    Comparison must re-read both properties, since either can be a getter. -/
def comparePlan : List String → Tree Check String
  | [] => .leaf "same"
  | key :: more =>
    let rest := comparePlan more
    .ask (.prior key) (.ask (.incoming key)
      (.ask (.equal key) (.leaf "same") (.leaf "different")) rest) rest

def lookup : Tree Check String :=
  .ask .found (comparePlan compareFields) (.leaf "new")

def projection (s : Source) : Json :=
  let kind := match s with
    | .manifest _ => "package"
    | .resolution => "relative"
    | _ => "node"
  strings [kind, s.name]

def rules : Json := .obj [
  ("fields",strings compareFields),("priority",strings priorities),
  ("lookup",lookup.encode Check.key Json.str), ("sources",.arr (sources.map projection)),
  ("initial",steps none),("matched",steps (some ()))]

def text : Json → Except Error String
  | .str s => .ok s
  | _ => .error invalid

/-- Nonfinite JS numbers are transmitted as JSON null, which matches
    their literal output. Actual null values are rejected by the host. -/
def atom : Json → Except Error String
  | .str s => .ok (quote s)
  | v@(.num _) | v@(.bool _) | v@(.null) => .ok v.render
  | _ => .error invalid

def member : Json → Except Error String
  | .arr [.str key,value] => do return "    " ++ quote key ++ " " ++ (← atom value)
  | _ => .error invalid

def field : Json → Except Error (List String)
  | .arr [.str k,.str s] => .ok (fieldText k (.str s))
  | .arr [.str k,.str "literal",.str raw] => .ok ["  " ++ k ++ " " ++ raw]
  | .arr [.str _,.arr []] => .ok []
  | .arr [.str k,.arr items] => do return ("  " ++ k ++ ":") :: (← items.mapM member)
  | _ => .error invalid

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "scan",.str s] => .ok (.arr ((scan s).toList.map event))
  | .arr [.str "split",.arr chunks] => do return strings (splitChunks (← chunks.mapM text))
  | .arr [.str "entry",.arr specs,.arr fields] => do
    return .str (JS.trim (formatEntry (← specs.mapM atom) (← fields.mapM field).flatten))
  | .arr [.str "file",.arr entries] => do return .str (formatFile (← entries.mapM text))
  | _ => .error invalid

end Vnpm.Api.ArbYarn
