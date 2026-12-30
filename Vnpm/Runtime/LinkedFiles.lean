import Vnpm.Runtime.InstallTree
import Vnpm.Runtime.StoreCleanup
import Vnpm.Install.Isolated.Hidden

namespace Vnpm.Runtime.Linked

open CLI Config Graph Install.Isolated

def bins (l : Layout) (e : Item) : List Install.BinLinks.Entry := Id.run do
  let some n := l.view.tree.node? e.origin | return []
  let some (parent,_) := slot l e | return []
  let dir := Location.join (modules parent) ".bin"
  let root := l.view.tree.opts.root
  let absolute := Path.absolute root dir
  return (Package.bins n.pkg).map fun (key,file) =>
    let dest := Location.join e.path file
    ⟨Location.join dir key, Location.join (e.target.getD e.path) file, Path.relative absolute (Path.absolute root dest)⟩

def observe (l : Layout) : IO Observed := do
  let root : System.FilePath := l.view.tree.opts.root
  let mut result : Observed := {}
  for e in l.byPath do
    let path := root / e.path
    if e.kind == .link then
      if let some dest := e.target then
        for bin in bins l e do
          if !(← (root / bin.destination).pathExists) then
            result := {result with missingBins := result.missingBins.insert dest}
    if !(← path.pathExists) then continue
    if let some dest := e.target then
      if !(← (root / dest).pathExists) then continue
      if (← IO.FS.realPath path) != (← IO.FS.realPath (root / dest)) then continue
    else
      if !(← Transaction.parents root e.path) || (← Transaction.kind path) != some .dir then
        throw (IO.userError s!"Unsafe store package: {e.path}")
    result := {result with present := result.present.insert e.path}
  return result

def buildBins (tx : Transaction.Session) (l : Layout) (items : List Item) : IO Unit := do
  let mask ← Extract.processMask
  let (members,packages) := items.partition (·.kind == .member)
  let mut seen : Locations := {}
  for e in Collate.sortBy packages (·.path) ++ Collate.sortBy members (·.path) do
    for bin in bins l e do
      if seen.contains bin.destination then continue
      seen := seen.insert bin.destination
      if Install.BinLinks.safe bin.script then Executables.create tx bin mask
      else
        let some loc := e.target | throw (IO.userError "Missing external target")
        let owner := Path.absolute tx.root.toString loc
        Transaction.requireRoot owner
        let some rel := Install.GlobalLayout.relativeScript owner (Path.absolute tx.root.toString bin.script) |
          throw (IO.userError ("Unexpected external executable path: " ++ bin.script))
        Executables.createFrom tx (.readOnly owner) {bin with script := rel} mask

def active (staged : Reify.Staged) (e : Item) :=
  !staged.failed.contains e.origin && !staged.failed.contains e.owner

/-- Compute each link relative to its final slot, while keeping the
    symlink itself under private staging until every package is ready.
    Workspace-only links participate in the diff but get no disk slot. -/
def stageLinks (s : Reify.Scheduled) (tx : Transaction.Session) (l : Layout) (p : Plan) :
    IO (Graph.Map String) := do
  let mut links := {}
  for e in p.changes.reverse do
    let some target := e.target | continue
    let timer := "reifyNode:" ++ e.path
    s.ctx.observer.start timer
    let rel := Path.relative (Path.parent (Path.absolute tx.root.toString e.path))
      (Path.absolute tx.root.toString target)
    if e.physical then
      unless permittedWrite l e do throw (IO.userError ("Unsafe linked install destination: " ++ e.path))
      let path ← tx.fresh
      symlink rel (tx.root / path)
      links := links.insert e.path path
    s.ctx.observer.stop timer
  return links

def prepare (s : Reify.Scheduled) (tx : Transaction.Session) (l : Layout) (p : Plan) :
    ExceptT Result IO (Reify.Scheduled × Reify.Staged) := do
  let obs := s.ctx.observer
  obs.start "reify:loadBundles"
  -- Every extraction here is below a store or bundle directory. The
  -- project node_modules precheck gives no physical slot priority, even
  -- when its logical origin has been hoisted to the project root.
  let nodes := s.plan.visits.filterMap (·.edit.desired?)
  let paths := p.changes.foldl (fun (m : Graph.Map String) e =>
    if e.target.isSome then m else m.insert e.origin e.path) {}
  obs.stop "reify:loadBundles"
  let s ← Reify.quick s s.tree
  obs.start "reify:unpack"
  let links ← stageLinks s tx l p
  let files ← Reify.prepareNodes s tx nodes {links} paths
  obs.stop "reify:unpack"
  return (s, files)

def publish (tx : Transaction.Session) (l : Layout) (todo : List (Task l)) (staged : Reify.Staged) :
    IO Unit := do
  let items := (todo.map (·.item)).filter (active staged)
  -- npm creates the enclosing directories during the sparse-tree pass,
  -- even if the optional child then fails to download.
  for task in todo do
    let e := task.item
    if !active staged e then
      tx.ensure (String.intercalate "/" (e.path.splitOn "/").dropLast)
      tx.retire e.path
  for e in items do
    let path ← if e.target.isSome then do
        let some path := staged.links[e.path]? | throw (IO.userError ("Missing staged link: " ++ e.path))
        pure path
      else do
        let some data := staged.packages[e.origin]? | throw (IO.userError ("Missing staged store file: " ++ e.path))
        pure data.staged
    tx.publish path e.path

end Vnpm.Runtime.Linked
