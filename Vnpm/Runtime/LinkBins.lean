import Vnpm.Install.Link
import Vnpm.Runtime.GlobalLayout

namespace Vnpm.Runtime.LinkBins

open Graph Config Install.Link

def withScope (tx : Transaction.Session) (t : Tree) (nodes : List Node) (roots : List String)
    (run : GlobalLayout.Scope → IO α) (reject : α → Bool := fun _ => false) : IO α := do
  let paths := nodes.filterMap fun n => do
    guard (n.isLink && !(Package.bins n.pkg).isEmpty && Install.Materialize.writable n)
    guard (access t.opts.root n.realpath roots == .explicitRoot)
    return n.realpath
  GlobalLayout.withSources ⟨tx,tx,{}⟩ run reject paths.eraseDups

/-- Resolve the source from the same first contender as the bin planner.
    Being inside a symlink installed by an earlier global link does not
    authorize edits to its target. Such scripts must already be ready. -/
def build (scope : GlobalLayout.Scope) (t : Tree) (nodes : List Node) (roots : List String) : IO Unit := do
  let root := scope.packages.root.toString
  let mask ← Extract.processMask
  let mut owners : Graph.Map String := {}
  for n in Install.BinLinks.ordered t nodes do
    for entry in Install.BinLinks.entries root t n do
      if !owners.contains entry.destination then owners := owners.insert entry.destination n.realpath
  for e in Install.BinLinks.plan root t nodes do
    let some owner := owners[e.destination]? | throw (IO.userError "Missing link owner")
    match access root owner roots with
    | .project => Executables.create scope.packages e mask
    | access =>
      let some rel := Install.GlobalLayout.relativeScript owner (Path.absolute root e.script) |
        throw (IO.userError ("Unexpected external executable path: " ++ e.script))
      let src ← if access == .explicitRoot then do
          let some tx := scope.sources[owner]? | throw (IO.userError "Missing explicit link session")
          pure (Executables.Source.managed tx)
        else do
          Transaction.requireRoot owner
          pure (Executables.Source.readOnly owner)
      Executables.createFrom scope.links src {e with script := rel} mask

end Vnpm.Runtime.LinkBins
