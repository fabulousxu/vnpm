import Vnpm.Install.Materialize

namespace Vnpm.Install.Retention

open Graph Resolver

/-- A declared patch that cannot be applied remains an error even
    when installation of the affected dependency is optional. -/
def patchPrefix := "EPATCH"

/-- Only transfer a direct child that is unchanged in the diff. A nested
    unchanged subtree moves with its first retained ancestor. -/
def keep (t : Tree) (parent : String) (unchanged failed : Locations) (n : Node) : Bool :=
  n.parent == some parent && Materialize.writable n && unchanged.contains n.location &&
    !failed.contains n.location && (Bundle.bundler t n.location).isNone

def children (t : Tree) (changes : Diff.Plan) (failed : Locations) : Graph.Map (List Node) := Id.run do
  let unchanged : Locations := .ofList changes.unchanged.toList
  let mut out := ({} : Graph.Map (List Node))
  for loc in changes.unchanged do
    let some n := t.node? loc | continue
    let some parent := n.parent | continue
    if keep t parent unchanged failed n then
      out := out.alter parent fun xs => some (n :: xs.getD [])
  return out

def disposable (t : Tree) (loc : String) :=
  (t.flagsAt loc).optional && (t.node? loc).any (fun n =>
    Materialize.writable n && !n.workspace && !n.isRoot && n.location == loc)

/-- A failed fetch can only deactivate an optional, replaceable branch.
    Require every member of the computed closure to pass this check. -/
def dropOnError (t : Tree) (prior : Locations) (loc : String) : Option Locations := do
  guard (disposable t loc)
  let drop ← (deactivate t prior loc).toOption
  guard (drop.contains loc && drop.toList.all (disposable t))
  return drop

/-- Recheck the destination independently at the two retirement sites.
    Neither an inconsistent index nor a failed-set supplied by the caller
    should be able to retire a project root or workspace. -/
def roots (t : Tree) (failed : Locations) : List Node :=
  t.all.filter fun n => failed.contains n.location && Materialize.writable n &&
    !n.workspace && !n.isRoot && !n.parent.any failed.contains

end Vnpm.Install.Retention
