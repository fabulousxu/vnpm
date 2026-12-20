import Vnpm.Install.BinLinks
import Vnpm.Graph.Selection

namespace Vnpm.Install.Rebuild

open Package Graph

def parse (ctx : Spec.Context) (raw : String) : Except Graph.Error Spec.Result := do
  let spec ← (Spec.parse ctx raw).mapError fun e => ⟨e.code,e.message⟩
  if spec.request.rawSpec == "*" || ["version","range","directory"].contains spec.type then
    return spec
  throw ⟨"", "`npm rebuild` only supports SemVer version/range specifiers"⟩

def applies (spec : Spec.Result) (n : Node) : Bool := Id.run do
  if spec.type == "directory" then return spec.fetch? == some n.path
  if spec.request.name != some n.name then return false
  if ["","*"].contains spec.request.rawSpec then return true
  return (spec.fetch?.bind (SemVer.Range.parse ·)).any (·.satisfies n.version)

def named (t : Tree) (specs : List Spec.Result) (n : Node) : Bool :=
  (Bundle.bundler t n.location).isNone && specs.any (applies · n)

def expand (t : Tree) (nodes : List Node) (rebuildBundle : Bool) : List Node := Id.run do
  if !rebuildBundle then return nodes
  let parents := nodes.filter fun n => !(n.pkg.get "bundleDependencies").items.isEmpty
  if parents.isEmpty then return nodes
  let chosen := Std.HashSet.ofList (nodes.map (·.location))
  return nodes ++ t.all.filter fun n =>
    !chosen.contains n.location && (Bundle.bundler t n.location).isSome &&
      parents.any (fun p => n.search.contains p.location)

/-- Only filesystem parents participate in Arborist's fsTop. A package
    installed inside another package is a new filesystem root. -/
def projectTop (t : Tree) (loc : String) : Nat → Bool
  | 0 => false
  | fuel + 1 =>
    loc.isEmpty || ((t.node? loc).bind (·.fsParent)).any (projectTop t · fuel)

def managed (t : Tree) (inert : Locations) (n : Node) : Bool :=
  n.isLink && ((n.parent == some "" && !inert.contains n.location) ||
    projectTop t n.target (t.nodes.size + 1))

def retained (t : Tree) (inert : Locations) (p : Diff.Plan) : List Node :=
  (p.unchanged.toList.filterMap t.node?).filter fun n =>
    !p.ignored.contains n.location && managed t inert n

/-- The rebuild command validates workspace flags, but doesn't pass
    workspace names to Arborist. Explicit filters operate on the inventory. -/
def select (t : Tree) (ctx : Spec.Context) (args : List String) (enabled : Bool) :
    Except Graph.Error (List Node) := do
  if !args.isEmpty then
    let specs ← args.mapM (parse ctx)
    return t.all.filter (named t specs)
  if enabled then return t.all
  let allowed ← Selection.withoutWorkspaces t
  return t.all.filter fun n => n.isRoot || allowed.contains n.location

end Vnpm.Install.Rebuild
