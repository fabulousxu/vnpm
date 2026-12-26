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
  GlobalLayout.withSources ⟨tx,tx,← IO.mkRef {},{}⟩ run reject paths.eraseDups

/-- Only explicitly selected link roots may have a writable session. -/
def build (scope : GlobalLayout.Scope) (t : Tree) (nodes : List Node) (roots : List String) : IO Unit :=
  Executables.build scope.packages t nodes scope.claimed roots scope.sources

end Vnpm.Runtime.LinkBins
