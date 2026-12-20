import Vnpm.Graph.Virtual

namespace Vnpm.Lockfile

open Config Graph

/-- Local resolutions in portable lockfiles are relative to their new
    owner, independent of the absolute project path. -/
def portable (root home origin raw : String) :=
  let src := Virtual.consistent ⟨origin, home⟩ raw
  match src.dropPrefix? "file:" with
  | some path => "file:" ++ Path.relative root path.toString
  | none => src

def relativeResolution (opts : Graph.Options) (n : Node) :=
  portable opts.root opts.home (if n.isLink then Path.parent n.path else n.path) n.resolved

end Vnpm.Lockfile
