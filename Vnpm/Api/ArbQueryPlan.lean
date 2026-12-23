import Vnpm.Api.ArbDecision
import Vnpm.Graph.Query.Evaluate

namespace Vnpm.Api.ArbQueryPlan
open ArbDecision Graph.Query

def source : Input → String
  | .empty => "empty"
  | .initial => "initial"
  | .inventory => "inventory"
  | .current => "current"

def action (op : String) :=
  if op == ">" then "child" else if op == "~" then "sibling"
  else if op == " " then "descendant" else "replace"

def matcher (m : Matcher) : Json :=
  .arr [.arr (m.path.map (fun key => (key.map Json.str).getD .null)),
    .str m.property,.str m.op,.str m.value,.bool m.insensitive]

def conditions (items : List Condition) : Json :=
  .arr (items.map fun c => .arr [.arr (c.severities.reverse.map Json.str),.arr (c.cwes.reverse.map Json.str)])

def reject (code message : String) : Json := .arr [.str "reject",.str code,.str message]

def kind (k : String) : Json :=
  match k with
  | "prod" | "workspace" | "bundled" => .arr [.str k]
  | "peer" | "dev" | "optional" => .arr [.str "inherited",.str k]
  | _ => reject "EQUERYNODEPTYPE" ("`." ++ k ++ "` is not a supported dependency type.")

def pseudo (name value : String) : Json :=
  match name with
  | "empty" | "extraneous" | "invalid" | "link" | "overridden" | "private"
  | "root" | "scope" | "deduped" | "missing" => .arr [.str name]
  | "path" | "type" | "outdated" => .arr [.str name,.str value]
  | _ => reject "EQUERYNOPSEUDO" ("`:" ++ name ++ "` is not a supported pseudo selector.")

def instruction (nested : Groups → Result) : Selector → Result
  | .all => .ok (.arr [.str "all"])
  | .id name => .ok (.arr [.str "id",.str name])
  | .dep k => .ok (kind k)
  | .attribute m => .ok (.arr [.str "attr",matcher m])
  | .version v => .ok (.arr [.str "semver",.str v.expression,matcher v.matcher,.str v.op])
  | .vuln cs => .ok (.arr [.str "vuln",conditions cs])
  | .pseudo name arg => .ok (pseudo name arg)
  | .nested name groups => do return .arr [.str name,← nested groups]

def step (nested : Groups → Result) (indexed : (String × Selector) × Nat) : Result := do
  let ((op,s),index) := indexed
  return .arr [.str (source (candidatesFor (index == 0) op)), .str (action op), ← instruction nested s]

def group (nested : Groups → Result) (indexed : List (String × Selector) × Nat) : Result := do
  let (g,index) := indexed
  return .arr [.str (source (groupStart (index == 0))), .arr (← g.zipIdx.mapM (step nested))]

/-- Serialize the shared selector tree without serializing graph nodes,
    whose identities, getters, constructors and mutable context are live. -/
def compile : Nat → Groups → Result
  | 0, _ => .error {message := "selector evaluation depth exceeded"}
  | fuel+1, groups => do return .arr (← groups.zipIdx.mapM (group (compile fuel)))

def failure (e : Graph.Error) : Error :=
  {code := e.code, message := e.message,
   name := if e.message.startsWith "Cannot read properties" then "TypeError" else "Error"}

def link := anyOf [["link"],["top","nested"]]
def matchId := anyOf [["folder"],["declared"]]
def direct := anyOf [["top","parent"]]
def fromLink := anyOf [["parent","outside"]]
def inherited := anyOf [["kind"],["flag"],["up"]]
def edgeType : Tree String Bool :=
  .ask "registry" (anyOf [["listed"]]) (anyOf [["equal"]])

def rules : Json := .obj [
  ("link",link.encode id Json.bool), ("id",matchId.encode id Json.bool),
  ("direct",direct.encode id Json.bool), ("fromLink",fromLink.encode id Json.bool),
  ("inherited",inherited.encode id Json.bool), ("edgeType",edgeType.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | .str query => do compile (query.length + 1) (← (parse query).mapError failure)
  | _ => .error invalid

end Vnpm.Api.ArbQueryPlan
