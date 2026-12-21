import Vnpm.Runtime.ExtensionModule
import Vnpm.Graph.Transform

namespace Vnpm.Runtime.Actual

open Graph

/-- Simultaneously requested children are attached when their metadata
    completes. A failed lstat needs no manifest read. An additional parent
    lookup delays scoped packages and a readlink delays successful links.
    Model the single-libuv-worker order when scanning the disk.
    Hidden lockfile traversal already has its own order. -/
def scanRank (n : Node) : Nat :=
  if n.isRoot then 0
  else if n.error.any (fun e => e.code == "ENOENT" && e.message.contains "lstat") then 1
  else if n.error.any (·.code == "ENOENT") then 2
  else (if n.isLink then 5 else 3) + (if n.name.startsWith "@" then 1 else 0)

/-- loadFSTree waits for all children of a package before descending
    into their node_modules. Preserve the order within each class of
    sibling reads when using one libuv worker. Hidden locks supply their
    own inventory order and do not use this disk traversal. -/
def inventory (nodes : List Node) : List Node :=
  -- A newly discovered target is registered with its link. A scoped
  -- link's extra directory read also delays its target.
  let targets := nodes.foldl (fun (s : Map Nat) n =>
    match n.link with
    | some loc => s.insert loc (min (scanRank n) (s[loc]?.getD (scanRank n)))
    | none => s) {}
  let rank := fun (n : Node) =>
    let depth := if n.isRoot then 0 else max 1 ((n.location.splitOn "node_modules/").length - 1)
    (depth, targets[n.location]?.getD (scanRank n))
  let ranked := nodes.map (fun n => (rank n,n))
  let ordered := ranked.mergeSort fun ((a,i),_) ((b,j),_) => a < b || (a == b && i <= j)
  ordered.map Prod.snd

def transform (opts : Graph.Options) (pkg : Json) (nodes : Array Node) :
    IO (Except Graph.Error (Option (Array Node))) :=
  ExtensionModule.withSession opts.root opts.extension opts.extensionHost fun module => do
    let mut effective := nodes
    if let some s := module then
      effective := (inventory nodes.toList).toArray
      for i in [:effective.size] do
        let some n := effective[i]? | continue
        if !Transform.installed n then continue
        match ← s.run n.pkg with
        | .error e => return .error e
        | .ok result => effective := effective.setIfInBounds i (Transform.updated n result)
    return do
      let table ← Package.Extensions.compile (pkg.get? "packageExtensions")
      if table.rules.isEmpty && module.isNone then return none
      let effective := if module.isSome then effective else (inventory nodes.toList).toArray
      let extended ← effective.mapM (Transform.extend table)
      let known := Std.HashMap.ofList (extended.toList.map fun n => (n.location,n))
      return some (extended.map (Transform.mirror known))

end Vnpm.Runtime.Actual
