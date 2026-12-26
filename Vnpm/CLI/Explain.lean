import Vnpm.CLI.Branch
import Vnpm.Config.Paths
import Vnpm.Data.Inspect
import Vnpm.Package.Update

namespace Vnpm.CLI.Explain

def style (color : Bool) (label : String) : String :=
  match label with
  | "extraneous" => paint color "31" "39" label
  | "dev" => paint color "34" "39" label
  | "optional" => paint color "35" "39" label
  | "peer" => paint color "95" "39" label
  | "bundled" => paint color "4" "24" (paint color "36" "39" label)
  | "workspace" => paint color "94" "39" label
  | "overridden" => paint color "2" "22" label
  | _ => label

def field (node : Json) (key : String) : String :=
  ((node.get? key).map Inspect.asString).getD "undefined"

def heading (node : Json) (color : Bool) : String :=
  let extras := ["extraneous", "dev", "optional", "peer", "bundled", "overridden"].filterMap fun key => do
    guard (node.get key == .bool true)
    return " " ++ style color key
  let pkg := field node "name" ++ "@" ++ field node "version"
  let title := paint (color && node.get "isWorkspace" == .bool true) "94" "39" pkg
  let path := node.text "location"
  title ++ String.join extras ++ (if path.isEmpty then "" else paint color "2" "22" ("\n" ++ path))

def edgeLabel (edge : Json) (color : Bool) : String :=
  let kind := edge.text "type"
  let spec := edge.text "spec"
  let dep := if kind == "workspace" then
      paint color "1" "22" (Config.Path.relative ((edge.get "from").text "location") (spec.drop 5).toString)
    else edge.text "name" ++ "@\"" ++ spec ++ "\""
  let dep := if edge.get "overridden" == .bool true then
      style color "overridden" ++ " " ++ dep ++ " (was \"" ++ edge.text "rawSpec" ++ "\")"
    else dep
  (if kind == "prod" then "" else style color kind ++ " ") ++
    (if edge.get "bundled" == .bool true then style color "bundled" ++ " " else "") ++ dep ++ " from "

def repairs (edge : Json) (color : Bool) : String := Id.run do
  let dim := paint color "2" "22"
  let mut notes := ""
  if let some data := edge.get? "packageExtensions" then
    notes := notes ++ dim (" (added by packageExtensions[\"" ++ field data "selector" ++
      "\"]." ++ field data "field" ++ "." ++ edge.text "name" ++ ")")
  if let some data := edge.get? "npmExtension" then
    notes := notes ++ dim (" (changed by .npm-extension " ++ field data "extensionPoint" ++
      " " ++ field data "field" ++ "." ++ edge.text "name" ++ ")")
  return notes

def originId (node : Json) : String :=
  field node "name" ++ "@" ++ field node "version" ++ ":" ++ field node "location"

/-- Only the current branch is on the stack. Returning from a child must
    not suppress an identical dependency reached through another sibling. -/
def renderEdge {m : Type → Type} [Monad m] (edge : Json) (color : Bool)
    (seen : List String) (descend : Json → List String → m String) : m String := do
  let origin := edge.get "from"
  let root := !Package.Update.truthy (origin.get "name") && !Package.Update.truthy (origin.get "version")
  let key := originId origin
  let message ← if root then pure "the root project"
    else if seen.contains key then pure (heading origin color)
    else descend origin (key :: seen)
  return edgeLabel edge color ++ message ++ repairs edge color

/-- The command expects a complete tree, while an ERESOLVE message can
    deliberately restrict the number of visible edges and stop at a heading. -/
def renderWith {m : Type → Type} [Monad m] (color : Bool)
    (rows : Json → Nat → List Json × String) (leaf : Json → m String)
    (node : Json) (seen : List String) : Nat → m String
  | 0 => leaf node
  | fuel + 1 => do
    let (edges, more) := rows node (fuel + 1)
    let descend := fun origin path => renderWith color rows leaf origin path fuel
    let lines ← edges.mapM fun edge => renderEdge edge color seen descend
    let links ← (node.get "linksIn").items.mapM (descend · seen)
    let lines := lines ++ (if more.isEmpty then [] else [more]) ++ links
    let text := if lines.isEmpty then "" else ("\n" ++ String.intercalate "\n" lines).replace "\n" "\n  "
    return heading node color ++ text

def render (node : Json) (color : Bool) : Nat → Except String String :=
  renderWith color (fun n _ => ((n.get "dependents").items, ""))
    (fun _ => .error "explanation render depth exceeded") node []

end Vnpm.CLI.Explain
