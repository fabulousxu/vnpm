import Vnpm.Graph.Tree

namespace Vnpm.Graph

abbrev Locations := Std.HashSet String

namespace Walk

structure Queue where
  pending : List String := []
  visited : Locations := {}

def Queue.push (q : Queue) (loc : String) : Queue :=
  if q.visited.contains loc then q
  else ⟨loc :: q.pending, q.visited.insert loc⟩

def reachableFrom (next : String → List String) (q : Queue) : Nat → Except Error Locations
  | 0 => if q.pending.isEmpty then .ok q.visited else .error ⟨"", "graph traversal limit exceeded"⟩
  | fuel + 1 => do
    let loc :: rest := q.pending | return q.visited
    reachableFrom next ((next loc).foldl Queue.push {q with pending := rest}) fuel

def reachable (tree : Tree) (starts : List String) (keep : Edge → Bool := fun _ => true) :
    Except Error Locations :=
  let children := fun loc =>
    match tree.node? loc with
    | none => []
    | some node => node.link.toList ++ ((tree.edgesOut loc).filter keep).filterMap (·.dest)
  reachableFrom children (starts.foldl Queue.push {}) tree.nodes.size

end Walk

end Vnpm.Graph
