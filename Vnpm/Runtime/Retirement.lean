import Vnpm.Runtime.TreeLog
import Vnpm.Runtime.Digest
import Vnpm.Install.Command

namespace Vnpm.Runtime.Retirement

open Config Graph Install

def shallow (change : Diff.Change) : Option Node :=
  if change.parent.isEmpty then
    match change.edit with
    | .remove n | .change n _ => some n
    | .add _ => none
  else none

def slots (tree : Tree) (n : Node) : List String :=
  n.path :: (Command.binFiles tree n).map Prod.fst

def verb (retired : Bool) := if retired then "retired" else "deleted"

def mark (retired : Bool) (paths : List String) (color : Bool) :=
  "reify mark " ++ verb retired ++ " " ++ Inspect.value (some (.arr (paths.map Json.str))) color

/-- Upstream logical retirement labels. Only the final component is a
    hint for the transaction. A predictable name is never a destination. -/
def tag (digest : String) := (digest.toList.filter Char.isAlphanum).take 8

def leaf (path digest : String) :=
  "." ++ (Path.sections path).getLast?.getD "" ++ "-" ++ String.ofList (tag digest)

structure Plan where
  destinations : Json.Fields := []
  hints : Graph.Map String := {}

def Plan.record (p : Plan) (root path digest : String) : Plan :=
  let hint := leaf path digest
  let target := Path.absolute (Path.parent path) hint
  {destinations := (path, .str target) :: p.destinations,
   hints := p.hints.insert (Path.relative root path) hint}

def plan (l : TreeLog.Listener) (tree : Tree) (diff : Diff.Plan) : IO (Graph.Map String) := do
  unless l.wants .silly do return {}
  let mut p : Plan := {}
  for n in diff.changes.toList.filterMap shallow do
    let paths := slots tree n
    l.emit .silly (mark true paths)
    for path in paths do
      if p.hints.contains (Path.relative tree.opts.root path) then continue
      let hash ← measure .sha1 path.toUTF8
      p := p.record tree.opts.root path hash.digest
  l.emit .silly fun color =>
    "reify moves " ++ Inspect.value (some (.obj p.destinations.reverse)) color
  return p.hints

/-- Start with the failing package, followed by the rest of the newly
    deactivated closure. A linked store entry also owns a logical link. -/
def dropped (tree : Tree) (subject : Node) (loc : String) (prior drop : Locations) :=
  let remaining := tree.all.filter fun n =>
    n.path != subject.path && drop.contains n.location && !prior.contains n.location
  if drop.contains loc && !prior.contains loc then subject :: remaining else remaining

def optional (l : TreeLog.Listener) (tree : Tree) (subject : Node) (loc : String)
    (prior drop : Locations) : IO Unit := do
  unless l.wants .verbose do return
  for n in dropped tree subject loc prior drop do
    l.message .verbose ("reify failed optional dependency " ++ n.path)
    l.emit .silly (mark false (slots tree n))

end Vnpm.Runtime.Retirement
