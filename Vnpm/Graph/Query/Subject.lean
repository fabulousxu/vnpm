import Vnpm.Graph.Query.Match
import Vnpm.Graph.Query.Vulnerable

namespace Vnpm.Graph.Query

/-- Results.collect uses a Set of JS objects. Only inventory lookups
    share identity across separate :missing calls. The graph contains a
    template per missing edge, not the result object itself. -/
inductive Subject
  | node (key : String)
  | missing (key : String) (generation : Nat) (selector : Bool)
  | absent
  deriving Repr, DecidableEq, Hashable

namespace Subject

def location : Subject → String
  | .node loc | .missing loc .. => loc
  | .absent => "\x00null"

def fromSelector : Subject → Bool
  | .missing _ _ b => b
  | _ => false

/-- :has sets the target to its input. Under :is and :not it is a
    selector object, whose constructor doesn't create an Arborist Node. -/
def instantiate (tree : Tree) (templates : List String) (scope : Option Subject) (generation : Nat) :
    Except Error (List Subject × Nat) := do
  if !templates.isEmpty && scope == some .absent then
    throw (Vulnerable.readError "null" "constructor")
  -- With a Link as the target, {pkg} supplies neither a realpath
  -- nor a target node. An empty scan never invokes the constructor.
  if !templates.isEmpty && scope.any (fun item => (tree.node? item.location).any Node.isLink) then
    throw ⟨"", "must provide realpath for Link node"⟩
  let selector := (scope.map fromSelector).getD true
  return (templates.map (fun loc => .missing loc generation selector), generation + 1)

def root : Option Subject → Except Error (Option Subject)
  | none | some (.missing _ _ true) => .ok none
  | some (.node _) => .ok (some (.node ""))
  | some (.missing loc generation false) => .ok (some (.missing loc generation false))
  | some .absent => .error (Vulnerable.readError "null" "root")

/-- :type returns the target of a matching edge, even when it is null.
    Do not fail until a subsequent selector actually reads a field. -/
def access (item : Subject) (field : String) (memberName : Option String := none) :
    Except Error Unit := do
  if item == .absent then throw (Vulnerable.readError "null" field)
  if item.fromSelector then
    if let some key := memberName then throw (Vulnerable.readError "undefined" key)

def require (items : List Subject) (field : String) (memberName : Option String := none) :
    Except Error Unit := do
  for item in items do item.access field memberName

def packageField (matcher : Matcher) :=
  (matcher.path.findSome? id).getD matcher.property

def targetLocation (item : Subject) : Except Error String := do
  item.access "target"
  if item.fromSelector then
    throw ⟨"", "Cannot destructure property 'location' of 'node.target' as it is undefined."⟩
  return item.location

end Subject

end Vnpm.Graph.Query
