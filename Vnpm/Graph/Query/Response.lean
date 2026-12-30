import Vnpm.Graph.Query.Evaluate

namespace Vnpm.Graph.Query

def rank (n : Node) : Nat :=
  if !n.location.contains "node_modules/.store/" then 2 else if n.isLink then 0 else 1

def prefer (current candidate : Node) : Node :=
  if rank candidate > rank current then candidate else current

structure Response where
  rows : Array Node := #[]
  seen : Map Nat := {}
  /-- Missing nodes share graph metadata but never a result identity. -/
  instances : Std.HashMap Nat Subject := {}

def Response.add (r : Response) (node : Node) : Response := Id.run do
  if node.target.isEmpty || synthetic node.location then return {r with rows := r.rows.push node}
  if let some index := r.seen[node.target]? then
    return {r with rows := r.rows.modify index (prefer · node)}
  return {r with rows := r.rows.push node, seen := r.seen.insert node.target r.rows.size}

def Response.capture (r : Response) (node : Node) (item : Subject) : Response :=
  let next := r.add node
  if synthetic node.location then
    {next with instances := r.instances.insert r.rows.size item}
  else next

def Response.subject (r : Response) (index : Nat) (node : Node) : Subject :=
  r.instances[index]?.getD (.node node.location)

def row (ctx : Context) (state : EvalState) (node : Node) (item : Subject) : Except Error Json := do
  let t := ctx.tree
  let some target := t.node? node.target | throw ⟨"", "missing query target " ++ node.target⟩
  let logical := if target.inStore then node else target
  let missing := synthetic node.location
  let origins := (incoming ctx target.location).map fun e => Json.str e.src
  let children := (t.edgesOut target.location).filterMap fun e => e.dest.map Json.str
  let props : Json.Fields := [("pkgid", .str target.pkgid)] ++
    (if missing then [] else [("location", .str logical.location)]) ++ [
    ("path", if missing then .null else .str logical.path),
    ("realpath", if missing then .null else .str target.realpath),
    ("resolved", if target.resolved.isEmpty then .null else .str target.resolved),
    ("from", .arr origins), ("to", .arr children),
    ("dev", .bool (t.flagsAt target.location).dev),
    ("inBundle", .bool (Bundle.bundler t target.location).isSome),
    -- The upstream constructor takes this snapshot before filling its from array.
    ("deduped", .bool false), ("overridden", .bool (Listing.overridden t node)),
    ("queryContext", annotation state item)]
  return props.foldl (fun pkg (k, v) => pkg.set k v) target.pkg

def response {m : Type → Type} [Monad m] (ctx : Context) (fetch : Lookup m)
    (scopes : List String) (query : String) (advisories : Option (Advisories m) := none)
    (collate : Option (Collation m) := none) : EvalM m (List Json) := do
  let mut result : Response := {}
  for scope in scopes do
    for item in ← selectWith ctx fetch scope query advisories collate do
      let loc ← checked item.targetLocation
      let some n := ctx.tree.node? loc | throw ⟨"", "missing selected node " ++ loc⟩
      result := result.capture n item
  let state ← get
  checked (result.rows.toList.zipIdx.mapM fun (node,i) => row ctx state node (result.subject i node))

end Vnpm.Graph.Query
