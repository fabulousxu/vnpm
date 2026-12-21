import Vnpm.Runtime.BundleScan
import Vnpm.Runtime.Unpack

namespace Vnpm.Runtime.BundlePlan

open Graph CLI Config Install BundlePayload

structure Report where
  inventory : Inventory
  plan : Install.Diff.Plan

/-- Recompute the diff after discovering real children. Keep the full diff
    for reporting, but no owned child may become a separate fetch. -/
def update (s : Reify.Scheduled) (packets : List Packet) (complete := false)
    (mounts : Mounts := {}) :
    IO (Except Graph.Error Report) := do
  let cfg := s.ctx.cfg
  let inventory ← match BundlePayload.attach s.tree packets complete with
    | .error e => return .error e
    | .ok i => pure i
  let tree := inventory.tree
  if cfg.flag "package-lock-only" || inventory.supplied.isEmpty then return .ok ⟨inventory,s.plan⟩
  let options : Install.Diff.Options := {
    inert := s.solution.result.inert, omitted := s.ctx.settings.omitted
    missingBins := ← Reify.missingBins s.actual tree (binView mounts)
    patches := s.solution.patches
    filterNodes := Command.filters cfg s.actual tree s.ctx.change s.solution.prepared.settings }
  return do
    let plan ← Install.Diff.calculate s.actual tree options
    return ⟨inventory,{plan with ignored := plan.ignored.union inventory.removed}⟩

def checkDirectory (s : Reify.Scheduled) (n : Node) : IO (Option Result) := do
  let some path := n.resolved.dropPrefix? "file:" | return none
  let dir := Path.absolute s.ctx.loaded.ctx.cwd path.toString
  let cfg := s.ctx.cfg
  let file := Path.absolute dir "package.json"
  -- The complete-tree path passes the link-relative spec to pacote
  -- in the caller's cwd. Never pack a different directory by accident.
  for _ in [:2] do
    match ← (System.FilePath.mk file).metadata.toBaseIO with
    | .error (.noFileOrDirectory ..) => continue
    | .error e => throw e
    | .ok _ =>
      if (← IO.FS.realPath dir).toString != n.realpath then
        return some (commandError cfg "EINSTALL" ("Unexpected bundle directory: " ++ dir))
      return none
  let warning := HttpClient.retryWarning cfg n.resolved
  return some (Reify.attach (CLI.PackageError.missing cfg file) (warning ++ warning))

def complete (s : Reify.Scheduled) : IO (Except Result Report) := do
  let nodes := s.tree.all.filter fun n =>
    (declared n || (n.isLink && !(n.pkg.get "bundleDependencies").items.isEmpty)) &&
      !n.resolved.isEmpty && !s.solution.result.inert.contains n.location &&
      !(s.solution.initial.node? n.location).any (fun old =>
        old.version == n.version && old.resolved == n.resolved && old.integrity == n.integrity &&
        (s.solution.initial.edgesOut old.location).all (fun e =>
          !Bundle.explicit s.solution.initial e || e.dest.isSome))
  if nodes.isEmpty then return .ok ⟨{tree := s.tree},s.plan⟩
  -- Inspect archives outside the project even on a failing dry-run.
  -- Approved directory prepare scripts still run in their source cwd.
  try
    s.ctx.session.client.prepareArchive
    IO.FS.withTempDir fun dir => do
      Transaction.withSession (← IO.FS.realPath dir) fun tx => do
        let mask ← Extract.processMask
        let mut packets := #[]
        for n in nodes do
          if n.isLink then
            if let some err ← checkDirectory s n then return .error (Reify.attach err s.messages)
            continue
          match ← (Unpack.stage s tx n mask).run with
          | .error e => return .error (Reify.attach e.result s.messages)
          | .ok data => packets := packets.push (← BundleScan.packet s.tree.opts n (tx.root / data.staged) true)
        match ← update s packets.toList true with
        | .error e => return .error (Reify.attach (← Reify.diagnostic s.ctx e) s.messages)
        | .ok report => return .ok report
  catch e => return .error (Reify.attach (commandError s.ctx.cfg "EINSTALL" e.toString) s.messages)

def expanded (s : Reify.Scheduled) (tx : Transaction.Session) (sources : List Node)
    (packages : Graph.Map Unpack.Unpacked) : IO (Except Graph.Error Report) := do
  let mut packets := #[]
  let mut mounts : Mounts := {}
  for n in sources do
    let some info := packages[n.location]? | continue
    let stage := tx.root / info.staged
    let packet ← BundleScan.packet s.tree.opts n stage
    for member in packet.contents do
      mounts := mounts.insert member.node.location (n.path, stage.toString)
    packets := packets.push packet
  update s packets.toList (mounts := mounts)

def clean (tx : Transaction.Session) (inv : Inventory) : IO Unit := do
  for loc in inv.removed do
    let some n := inv.tree.node? loc | continue
    unless inv.supplied.contains loc && Materialize.writable n do
      throw (IO.userError ("Invalid archive cleanup target: " ++ loc))
    if !n.parent.any inv.removed.contains then
      tx.retire loc
      -- npm's final trash pass also discards bin paths of failed
      -- extraneous packages, including a collision in this new bundle.
      for bin in BinLinks.entries tx.root.toString inv.tree n do
        let some parent := n.parent | throw (IO.userError "Missing bundled bin parent")
        let dir := Location.join parent "node_modules/.bin/"
        unless bin.destination.startsWith dir && BinLinks.safe bin.destination do
          throw (IO.userError "Unsafe bundled bin cleanup")
        if ← Transaction.parents tx.root bin.destination then
          if (← Transaction.kind (tx.root / bin.destination)) == some .symlink then tx.retire bin.destination

end Vnpm.Runtime.BundlePlan
