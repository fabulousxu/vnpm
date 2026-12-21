namespace Vnpm.Resolver.Progress

/-- Processing boundaries in the solver. The default observer is silent.
    Clocks and diagnostics stay with the caller. -/
inductive Span where
  | init | actual | requests | inflate | metadata (loc : String)
  | build | node (loc : String) | flags
  deriving Repr, BEq, DecidableEq

inductive Event where
  | start (span : Span)
  | stop (span : Span)
  | warning (heading text : String)
  | detail (text : String)
  | malformed (position : Nat) (message : String)
  deriving Repr

abbrev Observer (m : Type → Type) := Event → m Unit

def ignore {m : Type → Type} [Pure m] : Observer m := fun _ => pure ()

end Vnpm.Resolver.Progress
