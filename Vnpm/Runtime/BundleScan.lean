import Vnpm.Install.BundlePayload
import Vnpm.Runtime.Actual
import Vnpm.Runtime.Transaction

namespace Vnpm.Runtime.BundleScan

open Graph Install.BundlePayload

/-- Inspect private extracted directories only. The reify transplant
    requires an _id. The earlier complete-tree scan has no such filter. -/
def scan (opts : Graph.Options) (owner parent : String) (dir : System.FilePath)
    (complete : Bool) (seen : Array (Child owner)) : Nat → IO (Array (Child owner))
  | 0 => throw (IO.userError "Bundle directory nesting limit exceeded")
  | fuel + 1 => do
    let mut out := seen
    for name in ← Actual.childNames dir.toString do
      let rel := Location.dependency "" name
      if !(← Transaction.parents dir rel) then continue
      let path := dir / rel
      if (← Transaction.kind path) != some .dir then continue
      if (← Transaction.kind (path / "package.json")) != some .file then continue
      let (pkg,err) ← Actual.readManifest path.toString
      if !complete && (err.isSome || !Package.Update.truthy (pkg.get "_id")) then continue
      let item ← match child opts owner parent name pkg with
        | .error e => throw (IO.userError e.message)
        | .ok item => pure item
      out ← scan opts owner item.node.location path complete (out.push item) fuel
    return out

def packet (opts : Graph.Options) (n : Node) (dir : System.FilePath) (complete := false) : IO Packet := do
  Transaction.requireRoot dir
  let nodes ← scan opts n.location n.location dir complete #[] 512
  return ⟨n.location,nodes.toList⟩

end Vnpm.Runtime.BundleScan
