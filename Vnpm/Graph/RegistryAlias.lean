import Vnpm.Graph.Overrides

namespace Vnpm.Graph.RegistryAlias

open Package

def atEdge (t : Tree) (owner : Node) (e : Edge) : Option Conflict := do
  let n ← e.dest.bind t.node?
  conflict? ⟨owner.realpath,t.opts.home⟩ e.toDependency n

def conflicts (t : Tree) : List Conflict :=
  t.all.flatMap fun n =>
    if n.isRoot || n.workspace then (t.edgesOut n.location).filterMap (atEdge t n) else []

/-- Leave the original lock available for ci. Revalidate incoming edges
    without evicting a provider still needed by a sibling. Workspaces can
    make competing requests even when installation starts with no lock. -/
def reconsider (t : Tree) (locked : Bool) : Except Error Tree := do
  if t.opts.workspaces.isEmpty && (!locked || (conflicts t).isEmpty) then return t
  let index := {t.toIndex with opts.repairRegistrySlots := true}
  let next := Tree.reconnect index t.checks t.outgoing
  let next ← Overrides.applyProject next true
  return {next with flags := t.flags}

def Conflict.message (c : Conflict) :=
  s!"Invalid: lock file installs {c.locked} at {c.location} instead of {c.requested}"

end Vnpm.Graph.RegistryAlias
