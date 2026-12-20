import Vnpm.Graph.Tree
import Vnpm.Package.Transform

namespace Vnpm.Graph.Transform

open Config Package.Extensions

/-- Match Node.inNodeModules on the physical path, including the scope
    component. A top-level target can live under an intermediate directory
    without having a known graph parent. -/
def installed (n : Node) : Bool :=
  !n.isRoot && !n.isLink && !n.name.isEmpty &&
    n.realpath.endsWith ("/node_modules/" ++ n.name)

def updated (n : Node) (result : Option Applied) : Node :=
  match result with
  | none => n
  | some a => {n with pkg := a.pkg, moduleApplied := a.provenance}

def extend (table : Table) (n : Node) : Except Graph.Error Node := do
  if !installed n then return n
  let a ← table.apply n.pkg
  return {n with pkg := a.pkg, extensionApplied := a.provenance}

def mirror (nodes : Map Node) (n : Node) : Node := Id.run do
  let some loc := n.link | return n
  let some target := nodes[loc]? | return n
  if target.extensionApplied.isNone && target.moduleApplied.isNone then return n
  return {n with extensionApplied := target.extensionApplied,
                 moduleApplied := target.moduleApplied}

/-- Edge explanations use the first changed group in the same order as
    the extension interface, even when multiple groups changed. -/
def annotation (key name : String) (applied : Option Json) : Option Json := do
  let data ← applied
  let field ← fields.find? fun f => ((data.get f).items.filterMap Json.string?).contains name
  return ((Json.obj []).assign key (data.get? key)).set "field" (.str field)

end Vnpm.Graph.Transform
