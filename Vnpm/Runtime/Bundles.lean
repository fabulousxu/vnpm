import Vnpm.Archive.Bundles
import Vnpm.Runtime.Packlist
import Vnpm.Runtime.Actual

namespace Vnpm.Runtime.Bundles

open Vnpm.Archive

structure Folder where
  slot : String
  root : System.FilePath
  selection : Packlist.Selection

/-- Check both kinds of inventory against the canonical path on disk.
    Callers must keep the tree stable through collection. -/
def folder (base : System.FilePath) (n : Graph.Node) (pkg : Json)
    (workspaces : Option Bool := none) : IO (Except String Folder) := do
  let dir ← match Vnpm.Archive.Bundles.directory n with
    | .error e => return .error e
    | .ok d => pure (base / d)
  let .ok actual ← (IO.FS.realPath (base / n.location)).toBaseIO |
    return .error ("missing bundled package: " ++ n.location)
  if actual != dir || !(← dir.isDir) then return .error ("bundle target changed: " ++ n.location)
  match ← Runtime.Packlist.read dir pkg {bundled := true, linked := n.isLink} workspaces with
  | .error e => return .error e
  | .ok selection => return .ok ⟨n.location, dir, selection⟩

def suppliedFolders (root : System.FilePath) (data : Vnpm.Archive.Bundles.Supplied) :
    IO (Except String (Array Folder)) := do
  let base ← IO.FS.realPath root
  let mut out := #[]
  for (n, ws) in data.members do
    match ← folder base n n.pkg (some ws) with
    | .error e => return .error e
    | .ok f => out := out.push f
  return .ok out

/-- Inventory resolved by Arborist, including hidden-lock data. -/
def folders (root : System.FilePath) (home : String) (observed : Option Graph.Tree := none) :
    IO (Except String (Array Folder)) := do
  let base ← IO.FS.realPath root
  let tree ← match observed with
    | some tree =>
      if tree.opts.root != base.toString then return .error "bundle root changed"
      pure tree
    | none =>
      match ← loadActual {root := base.toString, home} with
      | .ok t => pure t
      | .error e => return .error e.message
  let nodes ← match Vnpm.Archive.Bundles.plan tree with
    | .ok nodes => pure nodes
    | .error e => return .error e.message
  let mut out := #[]
  for n in nodes do
    let some target := tree.node? n.target | return .error ("missing bundle target: " ++ n.location)
    match ← folder base n target.pkg with
    | .error e => return .error e
    | .ok f => out := out.push f
  return .ok out

end Vnpm.Runtime.Bundles
