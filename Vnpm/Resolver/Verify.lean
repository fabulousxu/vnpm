import Vnpm.Resolver.Requirements

namespace Vnpm.Resolver.Verify

open Graph

/-- Reasons why a declaration need not have a live, satisfying destination.
    The list of exceptions is observable on the returned certificate. -/
inductive Exemption where
  | extraneous | inert | external | bundled | absentOptional | inactiveOptional
  | retainedOptionalPeer | overriddenPeer
  deriving Repr, DecidableEq

structure Scope where
  tree : Tree
  settings : Settings
  inert : Locations
  conflicts : List EdgeId

structure Request where
  owner : Node
  dependency : Dependency
  deriving Repr

def Scope.requests (s : Scope) : List Request :=
  s.tree.all.flatMap fun n => n.deps.map (Request.mk n)

def Scope.exemption (s : Scope) (req : Request) : Option Exemption := Id.run do
  let t := s.tree
  let n := req.owner
  let d := req.dependency
  if (t.flagsAt n.location).extraneous then return some .extraneous
  if s.inert.contains n.location then return some .inert
  if !s.settings.follow && !n.search.contains "" then return some .external
  if !Mutation.owned t n.location && Bundle.contains n d.name then return some .bundled
  if let some e := edge? t n.location d.name then
    if d.kind.isOptional && e.dest.isNone then return some .absentOptional
    if d.kind.isOptional && e.dest.any s.inert.contains then return some .inactiveOptional
    if d.kind.isPeer && s.conflicts.contains (idOf e) then return some .overriddenPeer
    if s.settings.ignoreOptionalPeer e then return some .retainedOptionalPeer
  return none

/-- Recheck the actual resolution chain, the edge and its declared spec.
    The cached edge status alone is insufficient evidence. -/
def Scope.valid (s : Scope) (req : Request) : Bool :=
  let t := s.tree
  let fromLoc := req.owner.location
  let d := req.dependency
  match edge? t fromLoc d.name, resolve? t fromLoc d.name with
  | some e, some n =>
    decide (e.toDependency = d) && e.src == fromLoc && e.dest == some n.location &&
      e.problem.isNone && n.error.isNone && !s.inert.contains n.location && satisfies t n e
  | _, _ => false

def Scope.violations (s : Scope) :=
  s.requests.filter fun req => (s.exemption req).isNone && !s.valid req

structure Checked where
  private mk ::
  scope : Scope
  passed : scope.violations = []

def check (s : Scope) : Except Request Checked :=
  match h : s.violations with
  | [] => .ok ⟨s, h⟩
  | bad :: _ => .error bad

def Checked.exceptions (c : Checked) : List (Request × Exemption) :=
  c.scope.requests.filterMap fun r => (c.scope.exemption r).map (r, ·)

end Vnpm.Resolver.Verify
