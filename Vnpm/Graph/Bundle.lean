import Vnpm.Graph.Walk

namespace Vnpm.Graph.Bundle

def contains (node : Node) (name : String) : Bool :=
  (node.pkg.get "bundleDependencies").items.contains (.str name)

def explicit (tree : Tree) (edge : Edge) : Bool :=
  (tree.node? edge.src).any (contains · edge.name)

/-- Arborist shares the visited set across a bundler search. A deduplicated
    dependency belongs to a bundle only as far up as the bundler itself. -/
def lookup (tree : Tree) (loc : String) (seen : Locations) :
    Nat → Option String × Locations
  | 0 => (none, seen)
  | fuel + 1 => Id.run do
    if seen.contains loc then return (none, seen)
    let seen := seen.insert loc
    let some node := tree.node? loc | return (none, seen)
    let some parent := node.parent | return (none, seen)
    let (inherited, seen) := lookup tree parent seen fuel
    if inherited.isSome then return (inherited, seen)
    if (tree.node? parent).any (contains · node.name) then return (some parent, seen)
    let mut visited := seen
    for edge in tree.edgesIn loc do
      let (found, next) := lookup tree edge.src visited fuel
      if found == some parent then return (found, next)
      visited := next
    return (none, visited)

def bundler (tree : Tree) (loc : String) : Option String :=
  (lookup tree loc {} (tree.nodes.size + 1)).1

end Vnpm.Graph.Bundle
