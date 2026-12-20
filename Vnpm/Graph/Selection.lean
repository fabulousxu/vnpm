import Vnpm.Graph.Walk

namespace Vnpm.Graph.Selection

/-- Workspace roots are physical paths. Reached dependencies include their
    links and targets, plus immediate extraneous children without traversing them. -/
def workspaces (tree : Tree) (members : List String) (includeRoot := false) :
    Except Error Locations := do
  let extra := if includeRoot then
      (tree.edgesOut "").filterMap fun e => if e.kind == .workspace then none else e.dest
    else []
  let visited ← Walk.reachable tree (members ++ extra)
  return tree.all.foldl (fun result n =>
    if n.parent.any visited.contains && (tree.flagsAt n.location).extraneous then
      result.insert n.location
    else result) visited

def withoutWorkspaces (tree : Tree) : Except Error Locations := do
  let next := fun loc => (tree.edgesOut loc).filterMap fun edge => do
    let dest ← edge.dest
    let node ← tree.node? dest
    guard (!node.workspace)
    return dest
  let result ← Walk.reachableFrom next (Walk.Queue.push {} "") tree.nodes.size
  return result.erase ""

def allowed (tree : Tree) (members : List String) (enabled : Bool) :
    Except Error Locations := do
  if !enabled then withoutWorkspaces tree
  else if !members.isEmpty then workspaces tree members
  else return {}

end Vnpm.Graph.Selection
