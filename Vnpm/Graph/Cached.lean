import Vnpm.Graph.Actual

namespace Vnpm.Graph.Cached

def allowed (opts : Options) (force : Bool) : Bool := !opts.global && !force

/-- The hidden lock is allowed to replace child metadata, never the live project
    root. Standalone queries start with every node marked extraneous.
    A transplant into an explicit project root retains the original starting flags. -/
def build (opts : Options) (state : Lockfile.State) (root : Node) (localPkgs : Map Json)
    (transplant := false) :
    Except Error Tree := do
  if !state.options.hidden || !state.loaded then
    throw ⟨"ENOLOCK", "hidden lock is unavailable"⟩
  let records ← Virtual.records opts root.pkg state.packages localPkgs
  let nodes := root :: records.filter (!·.isRoot)
  let tree ← Tree.build opts (Actual.workspaces opts nodes) state.packages
  let tree ← Overrides.applyRoot tree
  let version := Lockfile.numericVersion (state.originalVersion.getD .null)
  let restored := Virtual.withLockedFlags (if version < 2 then Virtual.assignBundles tree else tree)
  if transplant then Flags.fromStart restored restored.flags else Flags.restart restored

end Vnpm.Graph.Cached
