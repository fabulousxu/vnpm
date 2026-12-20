import Vnpm.Runtime.IdealInput
import Vnpm.Resolver.Inflate
import Vnpm.Resolver.Ideal

namespace Vnpm.Runtime.Resolve

open Graph Resolver

abbrev Notes := List (String × String)

structure Failure where
  rejection : Ideal.Rejection
  notes : Notes := []

def failure (reason : Graph.Error) (notes : Notes := []) : Failure :=
  ⟨{error := .graph reason}, notes⟩

structure Solution where
  state : Lockfile.State
  source : IdealInput.Source
  initial : Tree
  prepared : Requests.Prepared
  result : Ideal.Result
  notes : Notes
  extensionHash : Option String
  after : Notes

/-- Preserve the initial inventory for ci and the request-adjusted
    metadata for saving. Only the verified result is an install target. -/
def solve {m : Type → Type} [Monad m] (seed : IdealInput.Seed) (s : Settings)
    (fetch : Candidate.Fetch m) (ctx : Package.Spec.Context) (change : Requests.Change)
    (limits : Ideal.Limits := {}) (prefetch : List Candidate.Request → m Unit := fun _ => pure ()) :
    ExceptT Failure m Solution := do
  let table ← ExceptT.mk (pure ((ExtensionRules.rules seed.tree).mapError (fun e => failure e)))
  let tree ← ExceptT.mk (pure ((ExtensionRules.refresh seed.tree table seed.state seed.extensionHash).mapError
    (fun e => failure e)))
  let inflated ← (Inflate.run fetch tree seed.state).run
  let i ← ExceptT.mk (pure (inflated.mapError (fun e => failure e)))
  let (change, selectNotes) := change.select i.tree
  let notes := i.warnings ++ selectNotes
  let pending ← (Requests.prepare fetch i.tree (seed.configure s) ctx change).run
  let p ← ExceptT.mk (pure (pending.mapError (fun e => failure e notes)))
  let notes := notes ++ p.warnings.map (fun note => ("idealTree", note))
  let proposed ← (Ideal.run p.tree p.settings fetch limits prefetch).run
  let result ← ExceptT.mk (pure (proposed.mapError fun e => Failure.mk e notes))
  return ⟨seed.state, seed.source, seed.tree, p, result, notes, seed.extensionHash,
    ExtensionRules.notes table result.tree⟩

def run (opts : IdealInput.Options) (s : Settings) (fetch : Candidate.Fetch IO)
    (ctx : Package.Spec.Context) (change : Requests.Change) (limits : Ideal.Limits := {})
    (prefetch : List Candidate.Request → IO Unit := fun _ => pure ()) :
    IO (Except Failure Solution) := do
  match ← IdealInput.read opts change with
  | .error e => return .error (failure e)
  | .ok seed => (solve seed s fetch ctx change limits prefetch).run

end Vnpm.Runtime.Resolve
