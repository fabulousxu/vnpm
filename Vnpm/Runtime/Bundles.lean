import Vnpm.Archive.Bundles
import Vnpm.Runtime.Packlist
import Vnpm.Runtime.Actual

namespace Vnpm.Runtime.Bundles

open Vnpm.Archive

structure Folder where
  slot : String
  root : System.FilePath
  selection : Packlist.Selection

/-- The inventory is read from the canonical directory. Check it against
    both the observed slot and its graph target, including hidden-lock data.
    Callers must keep the tree stable through collection. -/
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
    let dir ← match Vnpm.Archive.Bundles.directory n with
      | .error e => return .error e
      | .ok d => pure (base / d)
    let some target := tree.node? n.target | return .error ("missing bundle target: " ++ n.location)
    let .ok actual ← (IO.FS.realPath (base / n.location)).toBaseIO |
      return .error ("missing bundled package: " ++ n.location)
    if actual != dir || !(← dir.isDir) then return .error ("bundle target changed: " ++ n.location)
    match ← Runtime.Packlist.read dir target.pkg {bundled := true, linked := n.isLink} with
    | .error e => return .error e
    | .ok selection => out := out.push ⟨n.location, dir, selection⟩
  return .ok out

end Vnpm.Runtime.Bundles
