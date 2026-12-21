import Vnpm.Arborist.Save

namespace Vnpm.Arborist.Preview

open Install.Diff

def resolved (node : Graph.Node) : Json :=
  if node.resolved.isEmpty then .null else .str node.resolved

def describe (edit : Edit) (color : Bool) : String :=
  match edit with
  | .add n => "ADD " ++ n.location ++ " " ++
      (if n.resolved.isEmpty then Inspect.value (some .null) color else n.resolved)
  | .remove n => "REMOVE " ++ n.location
  | .change a b =>
    let change := Json.obj [("from",resolved a),("to",resolved b)]
    "CHANGE " ++ a.location ++ " " ++ Inspect.value (some change) color 10

/-- After the trash-list pass, a withdrawn link is its own root in the
    JS diff. Derive its displayed location without changing the write plan. -/
def forDisplay (tree : Graph.Tree) : Edit → Edit
  | .add n =>
    if n.isLink && !tree.nodes.contains n.location then
      .add {n with location := Config.Path.relative n.realpath n.path}
    else .add n
  | e => e

/-- Linked previews use the physical diff even for a tree-only workspace
    link. The proxy never set its resolved field in the empty case. -/
def display (o : Options) (tree : Graph.Tree) (e : Edit) (color : Bool) : String :=
  if !o.flag "global" && o.arb.text "installStrategy" == "linked" then
    match e with
    | .add n => if n.resolved.isEmpty then "ADD " ++ n.location ++ " " ++ Inspect.value none color
      else describe e color
    | _ => describe e color
  else describe (forDisplay tree e) color

def visible (plan : Plan) : List Edit :=
  (plan.visits.map (·.edit)).filter fun e => !e.node.location.isEmpty

inductive Action where
  | finish
  | missingDiff
  | print (target : Option Save.Target)
  deriving Repr, DecidableEq

/-- bin/reify.js and bin/prune.js inspect the diff before their final save.
    A lock-only invocation never constructed a diff. Reify changes the lock
    destination to the hidden lock unless the physical tree is linked. -/
def action (dry only save linked : Bool) : Action :=
  if !dry then .finish
  else if only then .missingDiff
  else .print (if save then some (if linked then .project else .hidden) else none)

def decide (o : Options) : Action :=
  action (o.flag "dryRun") (o.flag "packageLockOnly") (o.flag "save")
    (!o.flag "global" && o.arb.text "installStrategy" == "linked")

end Vnpm.Arborist.Preview
