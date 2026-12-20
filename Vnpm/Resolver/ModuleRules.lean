import Vnpm.Resolver.ExtensionRules

namespace Vnpm.Resolver.ModuleRules

open Graph Package.Extensions

structure Plan where
  hash : Option String
  refresh : Bool
  deriving Repr, BEq

/-- Ignoring the extension means reusing the locked graph and digest,
    including if the module on disk was removed. ci checks separately. -/
def plan (ignore : Bool) (state : Lockfile.State) (digest : Option String) : Plan :=
  if ignore then ⟨state.npmExtension.bind Json.string?,false⟩
  else ⟨digest,state.loaded && !ExtensionRules.sameHash state.npmExtension digest⟩

inductive Action where
  | keep
  | refetch
  | probe
  deriving Repr, DecidableEq

def eligible (n : Node) := !n.isRoot && !n.workspace && !n.isTop && !n.isLink

def action (p : Plan) (n : Node) : Action :=
  if !p.refresh || !eligible n then .keep
  else if n.moduleApplied.isSome then .refetch
  else if p.hash.isSome then .probe
  else .keep

abbrev Callback (m : Type → Type) := Json → m (Except Graph.Error (Option Applied))

def skip {m : Type → Type} [Monad m] : Callback m := fun _ => pure (.ok none)

/-- Inspect partial lock entries only to decide which ones to drop.
    Never install a probe's output in place of an authoritative manifest. -/
def refresh {m : Type → Type} [Monad m] (tree : Tree) (p : Plan) (probe : Callback m) :
    ExceptT Graph.Error m Tree := do
  if !p.refresh then return tree
  let mut affected : Locations := {}
  for n in tree.all do
    match action p n with
    | .keep => continue
    | .refetch => affected := affected.insert n.location
    | .probe =>
      if (← ExceptT.mk (probe n.pkg)).isSome then affected := affected.insert n.location
  if affected.isEmpty then return tree
  ExceptT.mk (pure (Mutation.remove tree affected))

end Vnpm.Resolver.ModuleRules
