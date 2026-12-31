import Vnpm.Runtime.IdealInput
import Vnpm.Graph.RegistryAlias
import Vnpm.Resolver.Inflate
import Vnpm.Resolver.Ideal
import Vnpm.Runtime.Patches

namespace Vnpm.Runtime.Resolve

open Graph Resolver

abbrev Notes := List (String × String)

structure Failure where
  rejection : Ideal.Rejection
  notes : Notes := []
  dropped : List Resolver.Patches.Selector := []

def failure (reason : Graph.Error) (notes : Notes := []) : Failure :=
  ⟨{error := .graph reason}, notes, []⟩

structure Solution where
  state : Lockfile.State
  source : IdealInput.Source
  initial : Tree
  prepared : Requests.Prepared
  result : Ideal.Result
  notes : Notes
  extensionHash : Option String
  after : Notes
  patches : Resolver.Patches.Plan := {}
  moduleHash : Option String := none

/-- Preserve the initial inventory for ci and the request-adjusted
    metadata for saving. Only the verified result is an install target. -/
def solve {m : Type → Type} [Monad m] (seed : IdealInput.Seed) (s : Settings)
    (fetch : Candidate.Fetch m) (ctx : Package.Spec.Context) (change : Requests.Change)
    (limits : Ideal.Limits := {}) (prefetch : List Candidate.Request → m Unit := fun _ => pure ())
    (transform : ModuleRules.Callback m := ModuleRules.skip) (notify : Progress.Observer m := Progress.ignore) :
    ExceptT Failure m Solution := do
  let table ← ExceptT.mk (pure ((ExtensionRules.rules seed.tree).mapError (fun e => failure e)))
  let tree ← ExceptT.mk (pure ((ExtensionRules.refresh seed.tree table seed.state seed.extensionHash).mapError
    (fun e => failure e)))
  let inflated ← (Inflate.run fetch tree seed.state notify).run
  let i ← ExceptT.mk (pure (inflated.mapError (fun e => failure e)))
  let next := RegistryAlias.reconsider i.tree (seed.source == .virtual)
  let base ← ExceptT.mk (pure (next.mapError (fun e => failure e i.warnings)))
  liftM (notify (.start .requests))
  let (change, selectNotes) := change.select base
  let notes := i.warnings ++ selectNotes
  for (k,v) in selectNotes do liftM (notify (.warning k v))
  let pending ← (Requests.prepare fetch base (seed.configure s) ctx change).run
  let p ← ExceptT.mk (pure (pending.mapError (fun e => failure e notes)))
  let p := {p with settings.explicit := p.settings.explicit ++ Global.explicit p.tree change}
  let notes := notes ++ p.warnings.map (fun note => ("idealTree", note))
  for msg in p.warnings do liftM (notify (.warning "idealTree" msg))
  liftM (notify (.stop .requests))
  let yarn := Lockfile.Yarn.parse seed.state.yarnRaw
  let pin : Candidate.Request → Except Graph.Error Candidate.Request := fun q => do
    if q.link || !q.full then return q
    let hint ← (Lockfile.Yarn.check ctx yarn seed.loaded q.spec).mapError fun e =>
      (⟨e.code, e.message⟩ : Graph.Error)
    return {q with hint}
  let provider : Candidate.Fetch m := fun q => match pin q with
    | .ok request => fetch request
    | .error e => pure (.error e)
  let batch := fun requests => prefetch (List.filterMap (fun q => (pin q).toOption) requests)
  let proposed ← (Ideal.run p.tree p.settings provider limits batch transform notify
    (change.beforeEdit s base)).run
  let result ← ExceptT.mk (pure (proposed.mapError fun e => Failure.mk e notes []))
  return ⟨seed.state, seed.source, seed.tree, p, result, notes, seed.extensionHash,
    ExtensionRules.notes table result.tree, {}, none⟩

private def warnings (tree : Tree) : IO Notes := do
  let mut notes := #[]
  for n in tree.all do
    if !n.workspace || n.isLink || n.isRoot then continue
    let dir := System.FilePath.mk n.realpath
    if (← (dir / ".npm-extension.mjs").pathExists) || (← (dir / ".npm-extension.cjs").pathExists) then
      notes := notes.push (ExtensionRules.ignored "npm-extension" n.name)
  return notes.toList

/-- Probe partial entries in the same session as full resolution, while
    preventing a probe from seeding the shared manifest cache. -/
def withModule (seed : IdealInput.Seed) (s : Settings) (fetch : Candidate.Fetch IO)
    (ctx : Package.Spec.Context) (change : Requests.Change) (limits : Ideal.Limits)
    (prefetch : List Candidate.Request → IO Unit)
    (notify : Progress.Observer IO := Progress.ignore) : IO (Except Failure Solution) := do
  let opts := seed.tree.opts
  let answer : Except Graph.Error (Except Failure Solution) ← ExtensionModule.withSession opts.root opts.extension opts.extensionHost fun session => do
    let callback : Bool → ModuleRules.Callback IO := fun memoize pkg =>
      match session with
      | none => pure (.ok none)
      | some ext => ext.run pkg memoize
    let plan := ModuleRules.plan opts.extension.ignore seed.state (session.map (·.hash))
    let tree ← match ← (ModuleRules.refresh seed.tree plan (callback false)).run with
      | .error e => return .error e
      | .ok tree => pure tree
    let result ← (solve {seed with tree} s fetch ctx change limits prefetch (callback true) notify).run
    let .ok sol := result | return .ok result
    let after := sol.after ++ (← warnings sol.result.tree)
    return .ok (.ok {sol with initial := seed.tree, moduleHash := plan.hash, after})
  return match answer with
    | .error e => .error (failure e)
    | .ok result => result

def run (opts : IdealInput.Options) (s : Settings) (fetch : Candidate.Fetch IO)
    (ctx : Package.Spec.Context) (change : Requests.Change) (limits : Ideal.Limits := {})
    (prefetch : List Candidate.Request → IO Unit := fun _ => pure ())
    (allowUnusedPatches := false) (audited : Option Tree := none)
    (notify : Progress.Observer IO := Progress.ignore) :
    IO (Except Failure Solution) := do
  match ← IdealInput.read opts change audited notify with
  | .error e => return .error (failure e)
  | .ok seed =>
    let proposed ← withModule seed s fetch ctx change limits prefetch notify
    let .ok solution := proposed | return proposed
    let t := solution.result.tree
    let read := Runtime.Patches.reader t.opts.root
    let drops ← IO.mkRef []
    match ← (Resolver.Patches.resolve t read change.remove allowUnusedPatches drops.set).run with
    | .error e => return .error ⟨⟨.graph e, solution.result.warnings⟩, solution.notes, ← drops.get⟩
    | .ok patches => return .ok {solution with patches}

end Vnpm.Runtime.Resolve
