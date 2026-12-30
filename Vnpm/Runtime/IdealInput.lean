import Vnpm.Resolver.Progress
import Vnpm.Resolver.Requests
import Vnpm.Runtime.Actual
import Vnpm.Runtime.Digest
import Vnpm.Runtime.Global

namespace Vnpm.Runtime.IdealInput

open Graph Resolver Config

inductive Source where
  | empty | actual | virtual
  deriving Repr, DecidableEq

structure Options where
  graph : Graph.Options
  lock : Lockfile.Options := {}
  useLock : Bool := true
  deriving Repr

structure Seed where
  tree : Tree
  state : Lockfile.State
  source : Source
  loaded : Bool
  suspect : Bool
  extensionHash : Option String := none

def considerLock (opts : Options) (change : Requests.Change) :=
  opts.useLock && !opts.graph.global && !change.updateAll

def source (opts : Options) (change : Requests.Change) (loaded : Bool) : Source :=
  if opts.graph.global then
    if !change.updateAll && !change.update.isEmpty then .actual else .empty
  else if change.updateAll then .empty
  else if loaded then (if opts.useLock then .virtual else .empty)
  else .actual

def reset (graph : Graph.Options) (opts : Lockfile.Options) : IO (Except Graph.Error Lockfile.State) := do
  let path := System.FilePath.mk graph.root / opts.filename
  let present ← if graph.global then pure false else do
    match ← path.metadata.toBaseIO with
    | .ok stat => pure (stat.type == .file)
    | .error (.noFileOrDirectory ..) => pure false
    | .error err => return .error ⟨"", err.toString⟩
  let version := opts.requested.getD Lockfile.defaultVersion
  let data := Json.obj [("lockfileVersion", .num version), ("requires", .bool true)]
  return Lockfile.load opts {data, loaded := present}

def Seed.configure (seed : Seed) (s : Settings) : Settings :=
  {s with loaded := seed.loaded, suspect := seed.suspect,
          transplanted := if seed.source == .actual then some seed.tree.flags else none}

def virtual (opts : Graph.Options) (pkg : Json) (state : Lockfile.State) :
    IO (Except Graph.Error Tree) := do
  let localPkgs ← linkManifests opts state
  return do
    let records ← Virtual.records opts pkg state.packages localPkgs
    let records := records.map fun n => if n.isRoot then Node.create opts.root "" pkg else n
    let tree ← Tree.build opts records state.packages
    let tree ← Overrides.applyRoot tree
    let old := Lockfile.numericVersion (state.originalVersion.getD .null) < 2
    Flags.calculate (if old then Virtual.assignBundles tree else tree)

/-- load-actual.js #transplant attaches root children before loose
    filesystem children. A root link brings its target along. For a disk
    scan the real links are already paired with their targets, but the
    synthesized links for undeclared workspaces were added afterwards. -/
def slotOrder (nodes : List Node) : Graph.Map Nat := Id.run do
  let mut positions := {}
  for (n, i) in nodes.zipIdx do
    if n.parent != some "" then continue
    let rank := 2 * i + 1
    positions := positions.insert n.location rank
    if let some loc := n.link then
      if !positions.contains loc then positions := positions.insert loc (rank + 1)
  return positions

def familyRank (positions : Graph.Map Nat) (last : Nat) (n : Node) : Nat :=
  if n.isRoot then 0 else
    let family := n.search.reverse[1]?.getD n.location
    positions[family]?.getD last

def transplant (nodes : List Node) : List Node :=
  if nodes.any (·.synthesized) then
    let rank := familyRank (slotOrder nodes) (2 * nodes.length + 1)
    nodes.mergeSort fun a b => rank a <= rank b
  else nodes

/-- buildIdealTree supplies an explicit root to both loaders. A root
    without package.json can still be used for explicit additions. -/
def validate (opts : Options) (change : Requests.Change) : Except Graph.Error Unit := do
  if opts.graph.global then Global.validate change
  Requests.validate ⟨opts.graph.root, opts.graph.home⟩ change

def read (opts : Options) (change : Requests.Change) (audited : Option Tree := none)
    (notify : Progress.Observer IO := Progress.ignore) :
    IO (Except Graph.Error Seed) := do
  let graph := opts.graph
  if let .error e := validate opts change then return .error e
  notify (.start .init)
  let .ok real ← (IO.FS.realPath graph.root).toBaseIO |
    return .error ⟨"ENOENT", s!"ENOENT: no such file or directory, lstat '{graph.root}'"⟩
  let graph := {graph with root := real.toString}
  let (pkg, err) ← if graph.global then pure (Json.obj [("dependencies", .obj [])], none)
    else Actual.readManifest graph.root fun raw =>
      let (offset, reason) := JsonError.original raw
      notify (.malformed offset reason)
  if let some e := err then
    if e.code == "EJSONPARSE" then return .error e
  let graph ← match ← graphMembers graph pkg with
    | .error e => return .error e
    | .ok options => pure options
  let load := considerLock opts change
  let data ← if load then loadLock graph.root graph.home opts.lock (install := true) else reset graph opts.lock
  let state ← match data with
    | .error e => return .error e
    | .ok state => pure state
  let origin := source opts change state.loaded
  let records ← match origin with
    | .empty => pure (Tree.build graph [Node.create graph.root "" pkg])
    | .virtual =>
      -- audit fix begins with an already loaded virtual tree. Its root
      -- includes the name inferred from the directory when absent.
      if let some t := audited then
        if t.opts.root == graph.root then pure (.ok t) else virtualFrom graph state
      else virtual graph pkg state
    | .actual => do
      notify (.start .actual)
      -- The public lock preference controls the virtual seed. Loading
      -- installed nodes separately still checks the hidden lock.
      let actual ← loadActual graph opts.lock (ready := notify (.stop .actual)) (transplant := true)
      pure <| do
        let t ← actual
        let rows := (transplant t.all).map fun n =>
          if n.isRoot && !graph.global then Node.create graph.root "" pkg
          -- A hidden lock records the commit, but cannot tell which
          -- symbolic ref the root requested when that commit was chosen.
          else {n with gitRef := .installed}
        let next ← Tree.build graph rows state.packages
        return {next with flags := t.flags}
  let tree ← match records with
    | .error e => return .error e
    | .ok tree => pure tree
  let tree ← match ← Global.update tree change with
    | .error e => return .error e
    | .ok updated => pure updated
  let loaded := state.loaded || (origin == .actual && tree.all.any (·.parent == some ""))
  let state := if loaded && !state.loaded then
      let version := Json.num (opts.lock.requested.getD Lockfile.defaultVersion)
      {state with loaded, version, originalVersion := some version}
    else state
  -- Parse selectors in solve, after loading any project extension.
  let raw := (tree.node? "").bind (·.pkg.get? "packageExtensions")
  let hash ← raw.mapM fun raw => do
    return (← measure .sha512 (Package.Extensions.canonical raw).toUTF8).render
  notify (.stop .init)
  return .ok ⟨tree, state, origin, loaded, load, hash⟩

end Vnpm.Runtime.IdealInput
